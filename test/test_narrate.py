"""Tests for narrate.py.  Run with kokoro's Python:

    ~/.kokoro-tts/.venv/bin/python -m unittest discover -s test -p 'test_*.py'
"""

import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
import soundfile as sf

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import narrate  # noqa: E402


class WritePieces(unittest.TestCase):
    def test_write_pieces_timings(self):
        lengths = {"egy": 24000, "kettő": 12000}
        speak = lambda text: [np.zeros(lengths[text], dtype=np.float32)]
        with tempfile.TemporaryDirectory() as tmp:
            wav = Path(tmp) / "out.wav"
            with sf.SoundFile(wav, "w", samplerate=narrate.SAMPLE_RATE,
                              channels=1, subtype="PCM_16") as f:
                times = narrate.write_pieces(
                    f, [("egy", 0.12), ("kettő", 0.6)], speak)
            duration = sf.info(wav).duration
        self.assertEqual(len(times), 2)
        for got, want in zip(times, [(0.0, 1.0), (1.12, 1.62)]):
            self.assertAlmostEqual(got["start"], want[0], places=6)
            self.assertAlmostEqual(got["end"], want[1], places=6)
        self.assertAlmostEqual(duration, 1.62 + 0.6, places=4)


if __name__ == "__main__":
    unittest.main()
