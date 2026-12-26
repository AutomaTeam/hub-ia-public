import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Labo LLM"))

from labo.conversations import Conversation


class CacheConversationsTests(unittest.TestCase):
    def setUp(self):
        self.conversation = Conversation(lambda _: None)

    def usage(self, **usage):
        self.conversation._evenement({
            "type": "result", "subtype": "success", "duration_ms": 1800, "usage": usage,
        })
        return self.conversation.state()["items"][-1]["text"]

    def stream(self, kind, **properties):
        self.conversation._evenement({"type": "stream_event", "event": {"type": kind, **properties}})

    def test_followup_displays_counts_from_completed_turn(self):
        line = self.usage(input_tokens=64, cache_read_input_tokens=9938, cache_creation_input_tokens=0)
        self.assertIn("9\u202f938 jetons repris, 64 lus", line)

    def test_cache_write_is_fresh_and_zero_hit_is_visible(self):
        self.assertIn("0 jetons repris, 42 lus",
                      self.usage(input_tokens=2, cache_creation_input_tokens=40, cache_read_input_tokens=0))

    def test_older_engine_without_cache_counts_still_shows_duration(self):
        self.assertEqual(self.usage(input_tokens=64, output_tokens=20), "terminé en 2 s")

    def test_memory_uses_cumulative_output_instead_of_adding_deltas(self):
        self.stream("message_start", message={"usage": {
            "input_tokens": 64, "cache_read_input_tokens": 9938, "cache_creation_input_tokens": 12,
        }})
        self.stream("message_delta", usage={"output_tokens": 7})
        self.stream("message_delta", usage={"output_tokens": 10})
        self.assertEqual(self.conversation.state()["memoire"], 10024)


if __name__ == "__main__":
    unittest.main()
