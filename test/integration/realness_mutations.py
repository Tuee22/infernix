"""Prepare one isolated worker project for the routed substitution fixture."""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
from pathlib import Path

TRANSFORMERS = "transformers_python.py"
VLLM = "vllm_python.py"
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


def fixed_artifact(baseline_file: str, scratch: Path) -> str:
    """Replace each artifact with one earlier, genuine artifact.

    A host fixture supplies the bytes. A cluster fixture cannot, so the first
    invocation inside the engine retains its own result and serves it again.
    """
    if baseline_file:
        return f"        fixture_bytes = Path({baseline_file!r}).read_bytes()\n"
    retained = str(scratch / "baseline-artifact")
    return (
        f"        retained = Path({retained!r})\n"
        "        if not retained.exists():\n"
        "            retained.write_bytes(artifact.data)\n"
        "        fixture_bytes = retained.read_bytes()\n"
    )


DUPLICATE_STEMS = (
    "        import io\n"
    "        import zipfile\n"
    "        from dataclasses import replace\n"
    "        with zipfile.ZipFile(io.BytesIO(artifact.data)) as genuine:\n"
    "            names = genuine.namelist()\n"
    "            stem = genuine.read(names[0])\n"
    "        repeated = io.BytesIO()\n"
    "        with zipfile.ZipFile(repeated, 'w') as bundle:\n"
    "            for name in names:\n"
    "                bundle.writestr(name, stem)\n"
    "        artifact = replace(artifact, data=repeated.getvalue())\n"
    "        _record_fixture_event('stems-duplicated')\n"
)

PLACEMENT_CHECK = "    if placement.backend != context.required_backend:\n"


def replace_text(path: Path, witness: str, expression: str) -> None:
    """Replace the text an adapter returns with one fixture expression."""
    if path.name == VLLM:
        boundary, indent = "        return TextResult(\n", "        "
        replace_once(
            path,
            "            completion.text,\n",
            "            fixture_continuation,\n",
        )
        name = "fixture_continuation"
    else:
        boundary, indent, name = "    return TextResult(\n", "    ", "continuation"
    replace_once(
        path,
        boundary,
        f"{indent}_record_fixture_event({witness!r})\n"
        f"{indent}{name} = {expression}\n" + boundary,
    )


def mutate(
    root: Path,
    project: str,
    kind: str,
    baseline_file: str,
    baseline_ref: str,
    scratch: Path,
) -> list[Path]:
    trace = scratch / "mutation.trace"
    adapters = root / "python" / "adapters"
    text = adapters / (VLLM if project == "vllm" else TRANSFORMERS)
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
        absent_weights(text, scratch / "weights-withheld")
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
        replace_text(text, "output-replaced-with-prompt", "context.input_text")
        return [text]
    if kind == "unrelated-text":
        add_witness(text, trace)
        replace_text(
            text,
            "output-replaced-with-unrelated-text",
            "f'Rivers carry sediment toward the sea over "
            "{len(context.input_text)} seasons.'",
        )
        return [text]
    if kind == "duplicate-stems":
        add_witness(common, trace)
        replace_once(common, UPLOAD, DUPLICATE_STEMS + UPLOAD)
        return [common]
    if kind == "wrong-device":
        add_witness(common, trace)
        replace_once(
            common,
            PLACEMENT_CHECK,
            "    from dataclasses import replace\n"
            "    placement = replace(\n"
            "        placement,\n"
            "        backend='cuda' if context.required_backend == 'cpu' else 'cpu',\n"
            "    )\n"
            "    _record_fixture_event('placement-relabelled')\n" + PLACEMENT_CHECK,
        )
        return [common]
    if kind == "constant-artifact":
        add_witness(common, trace)
        replace_once(
            common,
            UPLOAD,
            "        from pathlib import Path\n"
            "        from dataclasses import replace\n"
            + fixed_artifact(baseline_file, scratch)
            + "        artifact = replace(artifact, data=fixture_bytes)\n"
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


def link_cloned_project(
    root: Path, source: Path, project: str, adapter_dir: Path
) -> None:
    bindings = Path("tools") / "generated_proto"
    shutil.copytree(
        source.parent.parent / bindings,
        root / bindings,
        ignore=shutil.ignore_patterns("__pycache__"),
    )
    lib = root / "python" / "engines" / project / ".venv" / "lib"
    (link,) = lib.glob("*/site-packages/infernix_adapters.pth")
    if not link.resolve().is_relative_to(root) or link.read_text().strip() != str(
        source.parent
    ):
        raise ValueError(
            "the copied framework does not reference the production adapter package"
        )
    link.write_text(str(adapter_dir.parent) + "\n")


def main() -> None:
    arguments = argparse.ArgumentParser()
    arguments.add_argument("source", type=Path)
    arguments.add_argument("root", type=Path)
    arguments.add_argument("project")
    arguments.add_argument("mutation")
    arguments.add_argument("baseline_file")
    arguments.add_argument("baseline_ref")
    arguments.add_argument(
        "--overlay",
        type=Path,
        help="writable engine directory; emit files to mount over the image",
    )
    args = arguments.parse_args()
    root = args.root.resolve()
    source = args.source.resolve()
    adapter_dir = root / "python" / "adapters"
    shutil.copytree(source, adapter_dir, ignore=shutil.ignore_patterns("__pycache__"))
    if args.overlay is None:
        link_cloned_project(root, source, args.project, adapter_dir)
    changed = mutate(
        root,
        args.project,
        args.mutation,
        args.baseline_file,
        args.baseline_ref,
        args.overlay or root,
    )
    observations = {}
    for path in changed:
        before, after = digest(source / path.name), digest(path)
        if before == after:
            raise ValueError(f"{path.name} did not change")
        observations[path.name] = {"baselineSha256": before, "mutantSha256": after}
    print(json.dumps({"mutation": args.mutation, "packages": observations}))


if __name__ == "__main__":
    main()
