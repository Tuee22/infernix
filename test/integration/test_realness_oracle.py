from __future__ import annotations

import array
import io
import math
import struct
import unittest
import wave
import zipfile
import zlib
from pathlib import Path

import realness_oracle as oracle


def wave_signal(frequencies: tuple[int, ...], gain: float = 1) -> bytes:
    samples = (
        round(
            gain
            * 8000
            * sum(math.sin(2 * math.pi * tone * i / 8000) for tone in frequencies)
        )
        for i in range(16000)
    )
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as target:
        target.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
        target.writeframes(array.array("h", samples).tobytes())
    return buffer.getvalue()


def archive(first: bytes, second: bytes) -> bytes:
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as target:
        target.writestr("first.wav", first)
        target.writestr("second.wav", second)
    return buffer.getvalue()


def rgb_png(color: tuple[int, int, int]) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + kind
            + data
            + struct.pack(">I", zlib.crc32(kind + data))
        )

    data = (b"\x00" + bytes(color) * 32) * 32
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(data))
        + chunk(b"IEND", b"")
    )


def midi(pitches: list[int]) -> bytes:
    events = bytearray()
    for index, pitch in enumerate(pitches):
        events.extend([0 if index == 0 else 50, 144, pitch, 90])
        events.extend([0x82, 0x5E, 128, pitch, 0])  # 350 ticks at 1 ms/tick
    events.extend(b"\x00\xff\x2f\x00")
    return (
        b"MThd\x00\x00\x00\x06"
        + struct.pack(">HHH", 0, 1, 500)
        + b"MTrk"
        + struct.pack(">I", len(events))
        + events
    )


class MediaOracleTests(unittest.TestCase):
    def test_separation_compares_stems_to_mixture(self) -> None:
        frequencies = [100, 260]
        mixture = wave_signal((100, 260))
        stems = archive(wave_signal((100,)), wave_signal((260,)))
        report = oracle.separation(stems, mixture, frequencies)
        self.assertGreater(report["stems"]["first.wav"][0], report["baseline"][0])
        duplicate = archive(mixture, wave_signal((100, 260), gain=0.7))
        with self.assertRaisesRegex(oracle.Refusal, "^duplicate-stems$"):
            oracle.separation(duplicate, mixture, frequencies)

    def test_png_checks_content_after_decoding(self) -> None:
        red = rgb_png((220, 15, 15))
        self.assertEqual(oracle.image(red, 0)["match"], 1)
        with self.assertRaisesRegex(oracle.Refusal, "^color-mismatch$"):
            oracle.image(red, 2)
        with self.assertRaisesRegex(oracle.Refusal, "^invalid-media$"):
            oracle.image(red[:-8], 0)

    def test_midi_checks_note_timing_and_pitch(self) -> None:
        pitches = [60, 64, 67, 72]
        artifact = midi(pitches)
        self.assertEqual(
            oracle.melody(artifact, pitches, 0.4)["matchedPitches"], pitches
        )
        with self.assertRaisesRegex(oracle.Refusal, "^melody-mismatch$"):
            oracle.melody(artifact, [62, 65, 69, 74], 0.4)
        with self.assertRaisesRegex(oracle.Refusal, "^invalid-media$"):
            oracle.melody(artifact[:14], pitches, 0.4)

    def test_score_checks_notes_order_and_rhythm(self) -> None:
        source = (
            Path(__file__).resolve().parent.parent
            / "fixtures"
            / "omr-v1-descending.musicxml"
        )
        score = source.read_bytes()
        pitches = [72, 71, 69, 67, 65, 64, 62, 60]
        self.assertEqual(len(oracle.score(score, pitches)["notes"]), len(pitches))
        with self.assertRaisesRegex(oracle.Refusal, "^score-mismatch$"):
            oracle.score(score, pitches[::-1])
        with self.assertRaisesRegex(oracle.Refusal, "^score-mismatch$"):
            oracle.score(score.replace(b"<duration>1", b"<duration>2", 1), pitches)
        with self.assertRaisesRegex(oracle.Refusal, "^score-mismatch$"):
            oracle.score(score.replace(b"<note>", b"<note><chord/>", 1), pitches)


if __name__ == "__main__":
    unittest.main()
