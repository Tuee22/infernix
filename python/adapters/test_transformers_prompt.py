"""Behavioral checks for Transformers chat-template tokenization."""

from __future__ import annotations

import sys
import unittest
from collections import UserDict
from types import SimpleNamespace
from typing import Any
from unittest.mock import Mock, patch

from adapters.common import (
    AdapterContext,
    BackendPlacementError,
    ConversationTurn,
    CpuExecution,
    _decode_cpu_execution,
    inference_pb2,
    require_torch_backend,
)
from adapters.transformers_python import _tokenize_prompt, transform


class PromptTokenizationTests(unittest.TestCase):
    def test_chat_template_mapping_is_used_without_fallback(self) -> None:
        class Tokenizer:
            chat_template = "template"

            def apply_chat_template(self, messages: Any, **kwargs: Any) -> Any:
                self.messages = messages
                return UserDict({"input_ids": [42], "attention_mask": [1]})

            def __call__(self, text: str, **kwargs: Any) -> Any:
                raise AssertionError("chat-template result must not use fallback")

        tokenizer = Tokenizer()
        result = _tokenize_prompt(tokenizer, [ConversationTurn("user", "hello")])
        self.assertEqual(result, {"input_ids": [42], "attention_mask": [1]})
        self.assertEqual(tokenizer.messages, [{"role": "user", "content": "hello"}])


class CpuProfileTests(unittest.TestCase):
    def test_worker_rejects_an_incomplete_cpu_profile(self) -> None:
        request = inference_pb2.WorkerRequest(
            selected_engine="Transformers + PyTorch CPU"
        )
        with self.assertRaisesRegex(RuntimeError, "precision and thread"):
            _decode_cpu_execution(request)
        request.cpu_execution.weight_precision = (
            inference_pb2.WORKER_WEIGHT_PRECISION_FLOAT32
        )
        with self.assertRaisesRegex(RuntimeError, "positive thread"):
            _decode_cpu_execution(request)
        request.cpu_execution.intra_op_threads = 2
        self.assertEqual(
            _decode_cpu_execution(
                inference_pb2.WorkerRequest.FromString(request.SerializeToString())
            ),
            CpuExecution(inference_pb2.WORKER_WEIGHT_PRECISION_FLOAT32, 2),
        )

    def test_transformers_refuses_a_loader_with_constant_precision(self) -> None:
        load = Mock(return_value=SimpleNamespace(dtype="float32"))
        transformers = SimpleNamespace(
            AutoTokenizer=Mock(),
            AutoModelForCausalLM=SimpleNamespace(from_pretrained=load),
        )
        torch = SimpleNamespace(
            float32="float32", float16="float16", bfloat16="bfloat16"
        )
        context = Mock(spec=AdapterContext)
        context.model_id = "llm-smollm2-safetensors"
        context.required_backend = "cpu"
        context.cpu_execution = CpuExecution(
            inference_pb2.WORKER_WEIGHT_PRECISION_BFLOAT16, 2
        )
        with (
            patch.dict(sys.modules, torch=torch, transformers=transformers),
            patch(
                "adapters.transformers_python.get_model_path", return_value="/weights"
            ),
            self.assertRaisesRegex(
                RuntimeError, "loaded weights as float32, expected bfloat16"
            ),
        ):
            transform(context)
        self.assertEqual(load.call_args.kwargs["torch_dtype"], "bfloat16")

    def test_unavailable_mps_placement_refuses_before_loading_weights(self) -> None:
        load = Mock()
        cuda_available = Mock(return_value=True)
        torch = SimpleNamespace(
            backends=SimpleNamespace(mps=SimpleNamespace(is_available=lambda: False)),
            cuda=SimpleNamespace(is_available=cuda_available),
        )
        transformers = SimpleNamespace(
            AutoTokenizer=Mock(),
            AutoModelForCausalLM=SimpleNamespace(from_pretrained=load),
        )
        context = Mock(spec=AdapterContext)
        context.required_backend = "mps"
        context.cpu_execution = None
        with (
            patch.dict(sys.modules, torch=torch, transformers=transformers),
            patch("adapters.transformers_python.get_model_path") as weights,
            self.assertRaisesRegex(BackendPlacementError, "admitted mps backend"),
        ):
            transform(context)
        cuda_available.assert_not_called()
        weights.assert_not_called()
        load.assert_not_called()

    def test_admitted_cpu_placement_never_probes_accelerators(self) -> None:
        backend = SimpleNamespace()
        context = Mock(spec=AdapterContext)
        context.required_backend = "cpu"
        context.cpu_execution = CpuExecution(
            inference_pb2.WORKER_WEIGHT_PRECISION_FLOAT32, 2
        )
        self.assertEqual(require_torch_backend(backend, context), "cpu")

    def test_cpu_acknowledgement_reads_actual_backend_state(self) -> None:
        profile = CpuExecution(inference_pb2.WORKER_WEIGHT_PRECISION_FLOAT32, 2)
        backend = SimpleNamespace(
            float32="float32",
            float16="float16",
            bfloat16="bfloat16",
            set_num_threads=Mock(),
            set_num_interop_threads=Mock(),
            set_default_dtype=Mock(),
            get_num_threads=Mock(return_value=2),
        )
        with patch.dict(sys.modules, torch=backend):
            profile.configure()
            backend.set_num_threads.assert_called_once_with(2)
            backend.set_default_dtype.assert_not_called()
            self.assertEqual(
                profile.acknowledgement("float32"),
                inference_pb2.WorkerCpuExecution(
                    weight_precision=profile.weight_precision, intra_op_threads=2
                ),
            )
            self.assertNotEqual(
                profile.acknowledgement("float16").weight_precision,
                profile.weight_precision,
            )
            backend.get_num_threads.return_value = 8
            self.assertNotEqual(
                profile.acknowledgement("float32").intra_op_threads,
                profile.intra_op_threads,
            )
            profile.configure(use_default_dtype=True)
            backend.set_default_dtype.assert_called_once_with("float32")


if __name__ == "__main__":
    unittest.main()
