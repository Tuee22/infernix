"""The vLLM arena fits its grant, and prompts keep their conversation framing."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path
from typing import cast
from unittest.mock import Mock, patch

from adapters.common import AdapterContext, ConversationTurn
from adapters.vllm_python import (
    _device_arena_fraction,
    _generate,
    _require_model_weights,
)


class DeviceArenaTests(unittest.TestCase):
    def test_arena_tracks_grant_and_observed_device(self) -> None:
        context = Mock(spec=AdapterContext)
        context.require_device_mib.return_value = 12288
        with patch(
            "adapters.vllm_python._observed_device_envelope_mib", return_value=24576
        ):
            self.assertEqual(
                _device_arena_fraction(cast(AdapterContext, context)), 11264 / 24576
            )

    def test_grant_must_cover_residue_reserve(self) -> None:
        context = Mock(spec=AdapterContext)
        context.require_device_mib.return_value = 1024
        with patch(
            "adapters.vllm_python._observed_device_envelope_mib", return_value=24576
        ):
            with self.assertRaisesRegex(RuntimeError, "residue reserve"):
                _device_arena_fraction(cast(AdapterContext, context))


class PromptFramingTests(unittest.TestCase):
    turns = [
        ConversationTurn("user", "first"),
        ConversationTurn("assistant", "second"),
    ]

    def test_chat_template_receives_every_turn_with_its_role(self) -> None:
        engine = Mock()
        engine.get_tokenizer.return_value.chat_template = "template"
        _generate(engine, self.turns, "sampling")
        engine.chat.assert_called_once_with(
            [
                {"role": "user", "content": "first"},
                {"role": "assistant", "content": "second"},
            ],
            "sampling",
        )
        engine.generate.assert_not_called()

    def test_untemplated_model_replays_the_turns_in_order(self) -> None:
        engine = Mock()
        engine.get_tokenizer.return_value.chat_template = None
        _generate(engine, self.turns, "sampling")
        engine.generate.assert_called_once_with(
            ["user: first\nassistant: second"], "sampling"
        )
        engine.chat.assert_not_called()


class ModelWeightsTests(unittest.TestCase):
    def test_missing_checkpoint_is_named(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory) / "config.json").write_text("{}")
            with self.assertRaisesRegex(FileNotFoundError, "model.safetensors"):
                _require_model_weights(Path(directory))
            (Path(directory) / "model.safetensors").write_bytes(b"x")
            _require_model_weights(Path(directory))


if __name__ == "__main__":
    unittest.main()
