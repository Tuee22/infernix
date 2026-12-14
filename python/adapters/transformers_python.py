from __future__ import annotations

from collections.abc import Mapping
from time import monotonic_ns
from typing import Any, cast

from adapters.common import (
    AdapterContext,
    ConversationTurn,
    TextExecutionStages,
    TextResult,
    run_context_adapter,
    run_setup_from_argv,
)
from adapters.model_cache import get_model_path


class GenerationTiming:
    """Observe ready tokens yielded by Transformers' synchronous streamer."""

    def __init__(self) -> None:
        self.started = monotonic_ns()
        self.tokens = 0
        self.first_token = 0
        self.last_token = 0

    def put(self, value: Any) -> None:
        # The initial put is the input tensor. The single-row greedy path
        # subsequently puts each generated token after transferring it to CPU.
        if self.tokens > 0:
            self.last_token = monotonic_ns()
            if self.tokens == 1:
                self.first_token = self.last_token
        self.tokens += 1

    def end(self) -> None:
        pass

    def stages(self, prompt: int, generated: int) -> TextExecutionStages:
        if generated <= 0 or self.tokens != generated + 1:
            raise RuntimeError("Transformers omitted token timing evidence")
        return TextExecutionStages(
            prompt,
            self.first_token - self.started,
            generated - 1,
            self.last_token - self.first_token,
        )


def transform(context: AdapterContext) -> TextResult:
    # Phase 4 Sprint 4.7: real Transformers + PyTorch generation over a
    # prebuilt host wheel. The frameworks are lazy-imported so the
    # `poetry run check-code` gate stays machine-independent (see
    # documents/development/python_policy.md "Machine-Independent Gate
    # Invariant"); the wheel + weights are present only on cohort hardware.
    try:
        import torch
        from transformers import AutoModelForCausalLM, AutoTokenizer
    except ImportError as exc:
        raise RuntimeError(
            "transformers/torch are not installed in this engine venv; "
            "install the prebuilt host wheels for the transformers engine."
        ) from exc
    weights_dir = get_model_path(context.model_id)
    device = (
        "cpu" if context.cpu_execution is not None else _preferred_torch_device(torch)
    )
    if device == "cpu" and context.cpu_execution is None:
        raise RuntimeError(
            "the Transformers placement has no admitted CPU execution profile"
        )
    load_dtype = (
        context.cpu_execution.torch_dtype(torch)
        if context.cpu_execution is not None
        else "auto"
    )
    tokenizer = AutoTokenizer.from_pretrained(str(weights_dir), local_files_only=True)
    model = AutoModelForCausalLM.from_pretrained(
        str(weights_dir),
        torch_dtype=load_dtype,
        local_files_only=True,
        low_cpu_mem_usage=True,
    )
    if context.cpu_execution is not None and model.dtype != load_dtype:
        raise RuntimeError(
            f"Transformers loaded weights as {model.dtype}, expected {load_dtype}"
        )
    model = model.to(device)
    model.eval()
    # Phase 7 Sprint 7.31: this engine holds no state between requests, so the
    # verified prefix is replayed in full rather than a reuse being claimed.
    inputs = _tokenize_prompt(tokenizer, context.prompt_turns())
    inputs = {key: value.to(device) for key, value in inputs.items()}
    prompt_length = int(inputs["input_ids"].shape[1])
    if prompt_length + context.generation_bound > context.context_length:
        raise RuntimeError("Transformers prompt exceeds the admitted context length")
    with torch.no_grad():
        timing = GenerationTiming()
        generated = model.generate(
            **inputs,
            max_new_tokens=context.generation_bound,
            do_sample=False,
            pad_token_id=tokenizer.eos_token_id,
            streamer=timing,
        )
    generated_length = int(generated.shape[1]) - prompt_length
    continuation: str = tokenizer.decode(
        generated[0][prompt_length:], skip_special_tokens=True
    )
    return TextResult(
        continuation,
        positions=prompt_length + generated_length - 1,
        weight_dtype=model.dtype,
        stages=timing.stages(prompt_length, generated_length),
    )


def _tokenize_prompt(tokenizer: Any, turns: list[ConversationTurn]) -> dict[str, Any]:
    """Tokenize the whole verified prefix, newest turn last.

    A chat template is given every turn with its own role, which is what makes
    the model's answer depend on the conversation rather than on the last
    message alone. Without a template the turns are flattened in order, which is
    a weaker replay but still a replay; dropping the earlier turns would not be.
    """
    if getattr(tokenizer, "chat_template", None):
        messages = [{"role": turn.role, "content": turn.text} for turn in turns]
        try:
            templated = tokenizer.apply_chat_template(
                messages,
                add_generation_prompt=True,
                tokenize=True,
                return_dict=True,
                return_tensors="pt",
            )
        except TypeError:
            templated = None
        if isinstance(templated, Mapping):
            return dict(templated)
    flattened = "\n".join(f"{turn.role}: {turn.text}" for turn in turns)
    return cast(dict[str, Any], tokenizer(flattened, return_tensors="pt"))


def _preferred_torch_device(torch_module: Any) -> str:
    mps_backend = getattr(getattr(torch_module, "backends", object()), "mps", None)
    if mps_backend is not None and mps_backend.is_available():
        return "mps"
    cuda_available = getattr(
        getattr(torch_module, "cuda", object()), "is_available", None
    )
    if cuda_available is not None and cuda_available():
        return "cuda"
    return "cpu"


def main() -> int:
    return run_context_adapter(transform)


def setup() -> int:
    return run_setup_from_argv("transformers-python")


if __name__ == "__main__":
    raise SystemExit(main())
