import unittest

from soustitres.convert import convertir


class Base(unittest.TestCase):
    def test_srt_simple(self):
        srt = b"1\n00:00:01,000 --> 00:00:02,500\nBonjour\n\n2\n00:00:03,000 --> 00:00:04,000\nSalut\ntoi\n"
        vtt, avert = convertir(srt)
        self.assertEqual(vtt, "WEBVTT\n\n00:00:01.000 --> 00:00:02.500\nBonjour\n\n00:00:03.000 --> 00:00:04.000\nSalut\ntoi\n")
        self.assertEqual(avert, [])


if __name__ == "__main__":
    unittest.main()
