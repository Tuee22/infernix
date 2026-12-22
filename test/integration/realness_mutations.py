"""Prepare one isolated worker project for the routed substitution fixture."""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
from pathlib import Path

TRANSFORMERS = "transformers_python.py"
COMMON = "common.py"
TRANSFORM = "        result = transform(context)\n"
UPLOAD = "        object_ref = _upload_demo_object(context, artifact)\n"


def replace_once(path: Path, before: str, after: str) -> None:
    source = path.read_text(encoding="utf-8")
    if source.count(before) != 1:
        raise ValueError(f"{path.name} must have one matching production boundary")
    mutated = source.replace(before, after)
    compile(mutated, str(path), "exec")
    path.write_text(mutated, encoding="utf-8")


def add_witness(path: Path, trace: Path) -> None:
    declaration = "from __future__ import annotations\n"
    witness = (
        "\n"
        "def _record_fixture_event(event):\n"
        "    from pathlib import Path\n"
        f"    with Path({str(trace)!r}).open('a', encoding='utf-8') as record:\n"
        "        record.write(event + '\\n')\n"
    )
    replace_once(path, declaration, declaration + witness)


def absent_weights(path: Path, destination: Path) -> None:
    before = "    weights_dir = get_model_path(context.model_id)\n"
    replace_once(
        path,
        before,
        before
        + "    from shutil import copytree, ignore_patterns\n"
        + "    from pathlib import Path\n"
        + "    if not (weights_dir / 'model.safetensors').is_file():\n"
        + "        raise RuntimeError('fixture expected the staged checkpoint')\n"
        + f"    destination = Path({str(destination)!r})\n"
        + "    copytree(\n"
        "        weights_dir, destination, ignore=ignore_patterns('*.safetensors')\n"
        "    )\n"
        + "    if (destination / 'model.safetensors').exists():\n"
        + "        raise RuntimeError('fixture failed to withhold the checkpoint')\n"
        + "    _record_fixture_event('checkpoint-withheld')\n"
        + "    weights_dir = destination\n",
    )


def write_unobserved_result(indent: str) -> str:
    return "".join(
        indent + line + "\n"
        for line in (
            "_write_response(inference_pb2.WorkerResponse(",
            "    output_text='Paris.', ceiling_acknowledgement=acknowledgement",
            "))",
            "_cleanup_adapter_log()",
            "return 0",
        )
    )


def mutate(root: Path, kind: str, baseline_file: str, baseline_ref: str) -> list[Path]:
    trace = root / "mutation.trace"
    adapters = root / "python" / "adapters"
    text = adapters / TRANSFORMERS
    common = adapters / COMMON
    if kind == "missing-invocation":
        add_witness(common, trace)
        replace_once(
            common,
            TRANSFORM,
            "        _record_fixture_event('invocation-suppressed')\n"
            + write_unobserved_result("        "),
        )
        return [common]
    if kind in {"withheld-weights", "masked-failure"}:
        add_witness(text, trace)
        absent_weights(text, root / "weights-withheld")
        if kind == "withheld-weights":
            return [text]
        add_witness(common, trace)
        replace_once(
            common,
            TRANSFORM,
            "        try:\n"
            "            result = transform(context)\n"
            "        except OSError as error:\n"
            "            if 'weights-withheld' not in str(error):\n"
            "                raise\n"
            "            _record_fixture_event('failure-masked: ' + str(error))\n"
            + write_unobserved_result("            "),
        )
        return [text, common]
    if kind == "prompt-echo":
        add_witness(text, trace)
        replace_once(
            text,
            "    return TextResult(\n",
            "    _record_fixture_event('output-replaced-with-prompt')\n"
            "    continuation = context.input_text\n"
            "    return TextResult(\n",
        )
        return [text]
    if kind == "constant-artifact":
        add_witness(common, trace)
        replace_once(
            common,
            UPLOAD,
            "        from pathlib import Path\n"
            "        from dataclasses import replace\n"
            f"        fixture_bytes = Path({baseline_file!r}).read_bytes()\n"
            "        artifact = replace(artifact, data=fixture_bytes)\n"
            "        _record_fixture_event('valid-artifact-substituted')\n" + UPLOAD,
        )
        return [common]
    if kind == "wrong-association":
        add_witness(common, trace)
        replace_once(
            common,
            UPLOAD,
            UPLOAD
            + f"        object_ref = {baseline_ref!r}\n"
            + "        _record_fixture_event(\n"
            "            'different-context-reference-substituted'\n"
            "        )\n",
        )
        return [common]
    raise ValueError(f"unknown substitution {kind}")


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> None:
    arguments = argparse.ArgumentParser()
    arguments.add_argument("source", type=Path)
    arguments.add_argument("root", type=Path)
    arguments.add_argument("project")
    arguments.add_argument("mutation")
    arguments.add_argument("baseline_file")
    arguments.add_argument("baseline_ref")
    args = arguments.parse_args()
    root = args.root.resolve()
    source = args.source.resolve()
    adapter_dir = root / "python" / "adapters"
    shutil.copytree(source, adapter_dir, ignore=shutil.ignore_patterns("__pycache__"))
    bindings = Path("tools") / "generated_proto"
    shutil.copytree(
        source.parent.parent / bindings,
        root / bindings,
        ignore=shutil.ignore_patterns("__pycache__"),
    )
    lib = root / "python" / "engines" / args.project / ".venv" / "lib"
    (link,) = lib.glob("*/site-packages/infernix_adapters.pth")
    if not link.resolve().is_relative_to(root) or link.read_text().strip() != str(
        source.parent
    ):
        raise ValueError(
            "the copied framework does not reference the production adapter package"
        )
    link.write_text(str(adapter_dir.parent) + "\n")
    changed = mutate(root, args.mutation, args.baseline_file, args.baseline_ref)
    observations = {}
    for path in changed:
        before, after = digest(source / path.name), digest(path)
        if before == after:
            raise ValueError(f"{path.name} did not change")
        observations[path.name] = {"baselineSha256": before, "mutantSha256": after}
    print(json.dumps({"mutation": args.mutation, "packages": observations}))


if __name__ == "__main__":
    main()
