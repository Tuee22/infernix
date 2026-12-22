"""Independent decoders and measurements for the version 1 routed cases."""

from __future__ import annotations

import array
import io
import json
import math
import struct
import subprocess
import sys
import wave
import xml.etree.ElementTree as ET
import zipfile
import zlib
from collections import defaultdict
from pathlib import Path


class Refusal(ValueError):
    def __init__(self, reason: str, **properties: object) -> None:
        super().__init__(reason)
        self.reason = reason
        self.properties = properties


def require(
    condition: bool, reason: str = "invalid-media", **properties: object
) -> None:
    if not condition:
        raise Refusal(reason, **properties)


def pcm16(data: bytes) -> tuple[int, int, array.array]:
    with wave.open(io.BytesIO(data), "rb") as source:
        channels, width, rate, frames, *_ = source.getparams()
        require(
            channels in (1, 2)
            and width == 2
            and 8000 <= rate <= 48000
            and 0 < frames <= rate * 45
        )
        samples = array.array("h", source.readframes(frames))
        if sys.byteorder == "big":
            samples.byteswap()
        require(len(samples) == frames * channels)
        return rate, channels, samples


def mono(channels: int, samples: array.array) -> list[float]:
    if channels == 1:
        return list(samples)
    return [
        (left + right) / 2
        for left, right in zip(samples[::2], samples[1::2], strict=True)
    ]


def speech_audio(data: bytes, destination: Path) -> dict[str, object]:
    rate, channels, samples = pcm16(data)
    values = mono(channels, samples)
    power = sum(value * value for value in values) / len(values)
    seconds = len(values) / rate
    require(
        0.5 <= seconds <= 20 and power >= 64**2,
        "inaudible-speech",
        seconds=seconds,
        rms=math.sqrt(power),
    )
    # Whisper receives a separately decoded and resampled copy of the result.
    frames = array.array("h")
    for sample in range(int(seconds * 16000)):
        position, remainder = divmod(sample * rate, 16000)
        following = min(position + 1, len(values) - 1)
        frames.append(
            round(
                values[position]
                + remainder / 16000 * (values[following] - values[position])
            )
        )
    if sys.byteorder == "big":
        frames.byteswap()
    with wave.open(str(destination), "wb") as target:
        target.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        target.writeframes(frames.tobytes())
    return {
        "seconds": round(seconds, 3),
        "sampleRate": rate,
        "rms": round(math.sqrt(power)),
    }


def spectrum_shares(
    rate: int, values: list[float], frequencies: list[int]
) -> list[float]:
    # Read a common interior window. Spectral power is insensitive to phase,
    # and dividing by signal energy makes the comparison insensitive to gain.
    start = rate // 4
    width = min(rate, len(values) - start)
    require(width >= rate // 2)
    window = values[start : start + width : 8]
    energy = sum(sample * sample for sample in window) * len(window)
    if not energy:
        return [0.0] * len(frequencies)
    shares = []
    for frequency in frequencies:
        phase = 2 * math.pi * frequency * 8 / rate
        real = sum(
            value * math.cos(index * phase) for index, value in enumerate(window)
        )
        imag = sum(
            value * math.sin(index * phase) for index, value in enumerate(window)
        )
        shares.append(2 * (real**2 + imag**2) / energy)
    return shares


def separation(data: bytes, source: bytes, frequencies: list[int]) -> dict[str, object]:
    rate, channels, samples = pcm16(source)
    original = mono(channels, samples)
    stems = {}
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = archive.infolist()
        require(2 <= len(entries) <= 8 and len(set(archive.namelist())) == len(entries))
        for entry in entries:
            require(entry.filename.endswith(".wav") and entry.file_size <= 8 * 1024**2)
            stem_rate, stem_channels, stem_samples = pcm16(archive.read(entry))
            values = mono(stem_channels, stem_samples)
            require(stem_rate == rate and abs(len(values) - len(original)) <= rate // 8)
            require(any(values), "silent-stem", stem=entry.filename)
            for other, prior in stems.items():
                if len(prior) == len(values):
                    cross = sum(
                        left * right for left, right in zip(prior, values, strict=True)
                    )
                    magnitudes = math.sqrt(
                        sum(x * x for x in prior) * sum(x * x for x in values)
                    )
                    require(
                        abs(cross) / magnitudes < 0.9995,
                        "duplicate-stems",
                        stems=[other, entry.filename],
                    )
            stems[entry.filename] = values
    baseline = spectrum_shares(rate, original, frequencies)
    observed = {
        name: spectrum_shares(rate, values, frequencies)
        for name, values in stems.items()
    }
    # Permit every labeling/permutation. At least two distinct components must
    # be enriched by distinct stems above the original mixture's concentration.
    improved = {
        (name, index)
        for name, shares in observed.items()
        for index, (actual, mixed) in enumerate(zip(shares, baseline, strict=True))
        if actual >= max(mixed * 1.15, mixed + 0.02)
    }
    properties = {"baseline": baseline, "stems": observed}
    require(
        any(a != b and x != y for a, x in improved for b, y in improved),
        "separation-below-mixture-baseline",
        **properties,
    )
    return properties


def read_midi(data: bytes) -> list[tuple[int, float, float]]:
    stream = io.BytesIO(data)

    def read(handle: io.BytesIO, count: int) -> bytes:
        result = handle.read(count)
        require(len(result) == count)
        return result

    def varint(handle: io.BytesIO) -> int:
        value = 0
        for _ in range(4):
            byte = read(handle, 1)[0]
            value = (value << 7) | (byte & 127)
            if byte < 128:
                return value
        raise Refusal("invalid-media")

    require(read(stream, 8) == b"MThd\x00\x00\x00\x06")
    kind, track_count, ticks_per_quarter = struct.unpack(">HHH", read(stream, 6))
    require(kind in (0, 1) and 0 < track_count <= 64 and 0 < ticks_per_quarter < 32768)
    tempo = {0: 500000}
    notes = []
    for _ in range(track_count):
        require(read(stream, 4) == b"MTrk")
        length = int.from_bytes(read(stream, 4), "big")
        track = io.BytesIO(read(stream, length))
        tick, running = 0, None
        active: dict[tuple[int, int], list[int]] = defaultdict(list)
        while True:
            tick += varint(track)
            status = read(track, 1)[0]
            if status < 128:
                require(running is not None)
                track.seek(-1, io.SEEK_CUR)
                status = running
            if status == 255:
                event = read(track, 1)[0]
                payload = read(track, varint(track))
                running = None
                if event == 47:
                    require(
                        not payload and not track.read(1) and not any(active.values())
                    )
                    break
                if event == 81:
                    require(len(payload) == 3)
                    tempo[tick] = int.from_bytes(payload, "big")
                    require(tempo[tick] > 0)
            elif status in (240, 247):
                read(track, varint(track))
                running = None
            else:
                require(128 <= status < 240)
                running = status
                operation, channel = status >> 4, status & 15
                operands = read(track, 1 if operation in (12, 13) else 2)
                require(all(value < 128 for value in operands))
                if operation in (8, 9):
                    pitch, velocity = operands
                    key = (channel, pitch)
                    if operation == 9 and velocity:
                        active[key].append(tick)
                    elif active[key]:
                        onset = active[key].pop(0)
                        if tick > onset:
                            notes.append((pitch, onset, tick))
    require(not stream.read(1))
    tempi = sorted(tempo.items())

    def seconds(tick: int) -> float:
        elapsed = 0
        for index, (start, micros) in enumerate(tempi):
            if start >= tick:
                break
            following = tempi[index + 1][0] if index + 1 < len(tempi) else tick
            elapsed += (min(following, tick) - start) * micros
        return elapsed / ticks_per_quarter / 1_000_000

    return sorted(
        (pitch, seconds(start), seconds(end) - seconds(start))
        for pitch, start, end in notes
    )


def melody(data: bytes, pitches: list[int], note_seconds: float) -> dict[str, object]:
    notes = read_midi(data)
    matched = [
        pitch
        for index, pitch in enumerate(pitches)
        if any(
            measured_pitch == pitch
            and abs(onset - index * note_seconds) <= 0.18
            and 0.11 <= duration <= 1.7 * note_seconds
            for measured_pitch, onset, duration in notes
        )
    ]
    properties = {
        "notes": len(notes),
        "matchedPitches": matched,
        "expectedPitches": pitches,
    }
    require(
        len(matched) >= math.ceil(len(pitches) * 2 / 3), "melody-mismatch", **properties
    )
    return properties


def music_xml(data: bytes) -> bytes:
    if not data.startswith(b"PK\x03\x04"):
        return data
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        container = archive.getinfo("META-INF/container.xml")
        require(container.file_size <= 64 * 1024)
        root = ET.fromstring(archive.read(container))
        names = root.findall(".//{*}rootfile")
        require(bool(names))
        score = archive.getinfo(names[0].attrib["full-path"])
        require(score.file_size <= 8 * 1024**2)
        return archive.read(score)


def score(data: bytes, pitches: list[int]) -> dict[str, object]:
    root = ET.fromstring(music_xml(data))
    require(root.tag.split("}")[-1] == "score-partwise")
    parts = root.findall("./{*}part")
    require(len(parts) == 1, "score-mismatch", parts=len(parts))
    key_offsets = dict(C=0, D=2, E=4, F=5, G=7, A=9, B=11)
    notes = []
    division = 0
    for measure in parts[0].findall("./{*}measure"):
        require(
            not measure.findall("./{*}backup") and not measure.findall("./{*}forward"),
            "score-mismatch",
        )
        declared = measure.findtext("./{*}attributes/{*}divisions")
        if declared:
            division = int(declared)
        for note in measure.findall("./{*}note"):
            pitch = note.find("./{*}pitch")
            require(
                pitch is not None and note.find("./{*}chord") is None, "score-mismatch"
            )
            offset = key_offsets[pitch.findtext("./{*}step", "")]
            octave = int(pitch.findtext("./{*}octave", ""))
            alter = int(pitch.findtext("./{*}alter", "0"))
            require(division > 0)
            duration = int(note.findtext("./{*}duration", "0")) / division
            notes.append((12 * (octave + 1) + offset + alter, duration))
    properties = {"notes": notes, "expectedPitches": pitches}
    require(notes == [(pitch, 1) for pitch in pitches], "score-mismatch", **properties)
    return properties


def png_rows(data: bytes) -> tuple[int, int, list[bytes]]:
    require(data.startswith(b"\x89PNG\r\n\x1a\n"))
    payloads = []
    header = None
    offset = 8
    while True:
        require(offset + 12 <= len(data))
        length, kind = struct.unpack_from(">I4s", data, offset)
        start, end = offset + 8, offset + 8 + length
        require(end + 4 <= len(data))
        payload = data[start:end]
        require(
            zlib.crc32(kind + payload) == int.from_bytes(data[end : end + 4], "big")
        )
        if kind == b"IHDR":
            require(header is None and offset == 8 and length == 13)
            header = struct.unpack(">IIBBBBB", payload)
        elif kind == b"IDAT":
            require(header is not None)
            payloads.append(payload)
        elif kind == b"IEND":
            require(length == 0 and end + 4 == len(data))
            break
        offset = end + 4
    require(header is not None and bool(payloads))
    width, height, bits, color, compression, filtering, interlace = header
    require(
        32 <= width <= 2048
        and 32 <= height <= 2048
        and bits == 8
        and color in (2, 6)
        and compression == filtering == interlace == 0
    )
    channels = 3 if color == 2 else 4
    row_size = width * channels
    limit = (row_size + 1) * height
    decompressor = zlib.decompressobj()
    pixels = decompressor.decompress(b"".join(payloads), limit + 1)
    require(decompressor.eof and not decompressor.unused_data and len(pixels) == limit)
    prior = bytearray(row_size)
    rows = []
    for offset in range(0, len(pixels), row_size + 1):
        method = pixels[offset]
        require(method <= 4)
        current = bytearray(pixels[offset + 1 : offset + row_size + 1])
        for column, sample in enumerate(current):
            left = current[column - channels] if column >= channels else 0
            up = prior[column]
            diagonal = prior[column - channels] if column >= channels else 0
            if method == 4:
                estimate = left + up - diagonal
                prediction = min(
                    (left, up, diagonal), key=lambda value: abs(estimate - value)
                )
            else:
                prediction = (0, left, up, (left + up) // 2)[method]
            current[column] = (sample + prediction) & 255
        rows.append(
            bytes(current)
            if channels == 3
            else bytes(
                channel for index, channel in enumerate(current) if index % 4 != 3
            )
        )
        prior = current
    return width, height, rows


def colors(row: bytes, primary: int) -> list[int]:
    return [
        offset // 3
        for offset in range(0, len(row), 3)
        if row[offset + primary] >= 90
        and all(
            row[offset + primary] - row[offset + other] >= 35
            for other in (0, 1, 2)
            if other != primary
        )
    ]


def image(data: bytes, primary: int) -> dict[str, object]:
    width, height, pixels = png_rows(data)
    left, right = width // 4, 3 * width // 4
    center = [
        row[3 * left : 3 * right] for row in pixels[height // 4 : 3 * height // 4]
    ]
    count = (right - left) * len(center)
    match = sum(len(colors(row, primary)) for row in center) / count
    opposite = sum(len(colors(row, 2 - primary)) for row in center) / count
    properties = {
        "width": width,
        "height": height,
        "match": match,
        "opposite": opposite,
    }
    require(match >= 0.42 and match >= opposite * 2, "color-mismatch", **properties)
    return properties


def video(path: Path, primary: int, direction: int) -> dict[str, object]:
    result = subprocess.run(
        [
            "/usr/bin/ffmpeg",
            "-nostdin",
            "-v",
            "error",
            "-xerror",
            "-threads",
            "1",
            "-i",
            str(path),
            "-an",
            "-vf",
            "scale=48:32",
            "-frames:v",
            "241",
            "-pix_fmt",
            "rgb24",
            "-f",
            "rawvideo",
            "pipe:1",
        ],
        capture_output=True,
        check=True,
        timeout=40,
    )
    row_size, rows = 48 * 3, 32
    frame_size = rows * row_size
    frames, partial = divmod(len(result.stdout), frame_size)
    require(not partial and 8 <= frames < 241)
    centers = []
    for beginning in range(0, len(result.stdout), frame_size):
        columns = [
            column
            for row in range(beginning, beginning + frame_size, row_size)
            for column in colors(result.stdout[row : row + row_size], primary)
        ]
        centers.append(sum(columns) / len(columns) if len(columns) >= 24 else None)
    window = frames // 4
    first = [center for center in centers[:window] if center is not None]
    last = [center for center in centers[-window:] if center is not None]
    require(
        len(first) * 2 >= window and len(last) * 2 >= window,
        "motion-subject-missing",
        frames=frames,
    )
    delta = (sum(last) / len(last) - sum(first) / len(first)) / 48
    properties = {"frames": frames, "horizontalMotion": delta}
    require(direction * delta >= 0.25, "motion-mismatch", **properties)
    return properties


def run(family: str, path: Path, parameters: dict) -> dict[str, object]:
    require(0 < path.stat().st_size <= 128 * 1024**2)
    if family == "video-generation":
        return video(path, parameters["primary"], parameters["direction"])
    data = path.read_bytes()
    if family == "source-separation":
        return separation(
            data, Path(parameters["input"]).read_bytes(), parameters["frequencies"]
        )
    if family == "audio-to-midi" or (
        family == "music-transcription" and data.startswith(b"MThd")
    ):
        return melody(data, parameters["pitches"], parameters["noteSeconds"])
    if family in ("music-transcription", "optical-music-recognition"):
        return score(data, parameters["pitches"])
    if family == "image-generation":
        return image(data, parameters["primary"])
    if family == "audio-generation":
        return speech_audio(data, Path(parameters["decoded"]))
    raise Refusal("unknown-family", family=family)


def main() -> int:
    _, family, path, encoded = sys.argv
    try:
        properties = run(family, Path(path), json.loads(encoded))
    except Refusal as failure:
        print(json.dumps({"refusal": failure.reason, "properties": failure.properties}))
        return 1
    except (
        OSError,
        EOFError,
        ValueError,
        KeyError,
        struct.error,
        wave.Error,
        zipfile.BadZipFile,
        ET.ParseError,
        zlib.error,
        subprocess.SubprocessError,
    ) as failure:
        print(
            json.dumps(
                {"refusal": "decode-failed", "properties": {"diagnostic": str(failure)}}
            )
        )
        return 1
    print(json.dumps({"properties": properties}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
