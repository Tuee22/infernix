from __future__ import annotations

import gc
from contextlib import suppress
from pathlib import Path
from typing import Any

from adapters.common import (
    AdapterContext,
    ConversationTurn,
    TextExecutionStages,
    TextResult,
    WorkerPlacement,
    require_torch_backend,
    run_context_adapter,
    run_setup_from_argv,
)
from adapters.model_cache import get_model_path

# vLLM's requested arena does not include every allocation observed for the
# device process. Reserve space inside the grant for that residue; the sampler
# remains responsible for detecting any breach of the complete grant.
_DEVICE_RESIDUE_RESERVE_MIB = 1024


def _release_vllm_engine(engine: object | None) -> None:
    if engine is not None:
        llm_engine = getattr(engine, "llm_engine", None)
        engine_core = getattr(llm_engine, "engine_core", None)
        if engine_core is not None:
            with suppress(Exception):
                engine_core.shutdown()
        sleep = getattr(engine, "sleep", None)
        if callable(sleep):
            with suppress(Exception):
                sleep(level=2)

    with suppress(Exception):
        from vllm.distributed.parallel_state import cleanup_dist_env_and_memory

        cleanup_dist_env_and_memory()

    with suppress(Exception):
        import torch

        if torch.cuda.is_available():
            torch.cuda.synchronize()
            torch.cuda.empty_cache()
            torch.cuda.ipc_collect()
    gc.collect()


def _observed_device_envelope_mib() -> int:
    """Phase 6 Sprint 6.51 — the device's own total, in MiB.

    Read from the same NVML surface the sampler uses, so the arena's denominator
    is an observation of the card this pod was scheduled onto rather than a
    number anybody wrote down.
    """
    import torch

    if not torch.cuda.is_available():
        raise RuntimeError(
            "a device arena was requested on a host with no visible CUDA device"
        )
    total_bytes = int(torch.cuda.get_device_properties(0).total_memory)
    return total_bytes // (1024 * 1024)


def _device_arena_fraction(context: AdapterContext) -> float:
    """Phase 6 Sprint 6.51 — the admitted device quantity over the observed
    device envelope.

    The retired literal made the engine's device consumption follow from a
    fraction and from whichever card the pod was scheduled onto: change the card
    and the same model consumed a different amount; change the model and it
    consumed the same amount. A number with both of those properties is
    determined by the hardware, and admitting a model against a derived
    requirement while the engine sizes itself from the card leaves the admission
    decision with nothing downstream that respects it.

    Read out of the installed package rather than out of its documentation
    string, ``gpu_memory_utilization`` has exactly three uses: a startup check
    that free memory is at least the requested fraction of total, the sizing of
    the key/value cache arena, and a log line. No allocation path consults it
    afterwards. It is an admission input and an arena input, and every
    description of it as a limit is a category error.
    """
    admitted_mib = context.require_device_mib()
    envelope_mib = _observed_device_envelope_mib()
    if envelope_mib <= 0:
        raise RuntimeError(
            "the observed device envelope is not positive, so no arena fraction "
            "can be derived from it"
        )
    if admitted_mib > envelope_mib:
        raise RuntimeError(
            f"the admitted device quantity of {admitted_mib} MiB exceeds the "
            f"observed device envelope of {envelope_mib} MiB"
        )
    arena_mib = admitted_mib - _DEVICE_RESIDUE_RESERVE_MIB
    if arena_mib <= 0:
        raise RuntimeError(
            f"the admitted device quantity of {admitted_mib} MiB does not "
            f"cover the {_DEVICE_RESIDUE_RESERVE_MIB} MiB device residue reserve"
        )
    return arena_mib / envelope_mib


def _generate(engine: Any, turns: list[ConversationTurn], sampling: Any) -> Any:
    """Replay the whole verified prefix, newest turn last.

    A model with a chat template is given every turn with its own role; an
    instruct model handed an unframed transcript may end its turn without
    answering. A model without one receives the turns flattened in order.
    """
    if getattr(engine.get_tokenizer(), "chat_template", None):
        messages = [{"role": turn.role, "content": turn.text} for turn in turns]
        return engine.chat(messages, sampling)
    flattened = "\n".join(f"{turn.role}: {turn.text}" for turn in turns)
    return engine.generate([flattened], sampling)


def _require_model_weights(weights_dir: Path) -> None:
    """Name the missing checkpoint; the engine core reports only that it failed."""
    patterns = ("*.safetensors", "*.bin", "*.pt")
    if not any(any(weights_dir.glob(pattern)) for pattern in patterns):
        raise FileNotFoundError(
            f"no model weights (model.safetensors, *.bin or *.pt) in {weights_dir}"
        )


def transform(context: AdapterContext) -> TextResult:
    # Phase 4 Sprint 4.7: real vLLM generation over a prebuilt host wheel.
    # vLLM is lazy-imported (it is CUDA-Linux-centric and absent on other
    # hosts) so the quality gate stays machine-independent.
    import torch

    require_torch_backend(torch, context)
    try:
        from vllm import LLM, SamplingParams
    except ImportError as exc:
        raise RuntimeError(
            "vllm is not installed in this engine venv; install the "
            "prebuilt host wheel for the vLLM engine (CUDA Linux)."
        ) from exc
    weights_dir = get_model_path(context.model_id)
    _require_model_weights(weights_dir)
    # enforce_eager skips vLLM's torch.compile / CUDA-graph capture path, which
    # JIT-compiles kernels through torch inductor + triton and therefore needs a
    # host C compiler at runtime. The framework-free engine image ships no
    # toolchain, so the compile path raises InductorError ("Failed to find C
    # compiler") and the engine core fails to initialize; eager execution runs
    # the same real GPU inference without the toolchain dependency. The routed
    # smoke path asks for short continuations, so cap the KV-cache context window
    # instead of letting long-context model defaults make quantized rows flaky on
    # the single-GPU validation lane.
    llm_options = {
        "model": str(weights_dir),
        "enforce_eager": True,
        "max_model_len": context.context_length,
        "disable_log_stats": False,
        # Every row runs in half precision; a checkpoint's own bfloat16 default
        # carries too few mantissa bits to agree with the CPU reference.
        "dtype": "half",
        # Size the arena from the admitted device quantity after reserving room
        # for allocations outside it, over the observed device envelope.
        # A larger card now yields a *smaller* fraction for the same model, and
        # that inversion is the observable sign that the number has stopped
        # belonging to the hardware.
        "gpu_memory_utilization": _device_arena_fraction(context),
    }
    if context.model_id.endswith("-awq"):
        llm_options.update({"quantization": "awq"})
    elif context.model_id.endswith("-gptq"):
        llm_options.update({"quantization": "gptq"})
    engine = None
    try:
        engine = LLM(**llm_options)
        # Decoding is greedy, so a replicate of one conversation reproduces its
        # result and an answer depends only on the verified prefix and weights.
        sampling = SamplingParams(max_tokens=context.generation_bound, temperature=0.0)
        # Phase 7 Sprint 7.31: the engine is constructed per request, so the
        # verified prefix is replayed in full. A reuse is never claimed for a
        # backend whose state does not outlive the process that built it.
        outputs = _generate(engine, context.prompt_turns(), sampling)
        prompt_tokens = outputs[0].prompt_token_ids
        if prompt_tokens is None:
            raise RuntimeError("vLLM omitted the engine's prompt token count")
        completion = outputs[0].outputs[0]
        generation_positions = len(completion.token_ids) - 1
        metrics = engine.get_metrics()
        stage_times: list[int] = []
        for stage in ("prefill", "decode"):
            observations = [
                metric
                for metric in metrics
                if metric.name == f"vllm:request_{stage}_time_seconds"
                and metric.count > 0
            ]
            if len(observations) == 1 and observations[0].count == 1:
                stage_times.append(round(observations[0].sum * 1_000_000_000))
        stages = (
            TextExecutionStages(
                len(prompt_tokens), stage_times[0], generation_positions, stage_times[1]
            )
            if len(stage_times) == 2
            else None
        )
        return TextResult(
            completion.text,
            positions=len(prompt_tokens) + generation_positions,
            placement=WorkerPlacement(
                engine.llm_engine.vllm_config.device_config.device.type, weights_dir
            ),
            stages=stages,
        )
    finally:
        _release_vllm_engine(engine)


def main() -> int:
    return run_context_adapter(transform)


def setup() -> int:
    return run_setup_from_argv("vllm-python")


if __name__ == "__main__":
    raise SystemExit(main())
