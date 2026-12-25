"""Run with: python3 -m unittest discover home_assistant"""

import sys
import unittest
from pathlib import Path

sys.path.insert(
    0, str(Path(__file__).parent / "custom_components" / "scrubby_messages")
)

from messages import parse_messages  # noqa: E402


def body(**record):
    return {"code": 0, "data": {"content": [{"messageId": "m1", **record}]}}


class ParseMessagesTest(unittest.TestCase):
    def test_clean_water_message(self):
        self.assertEqual(
            parse_messages(
                body(
                    type=0,
                    source={"siid": "4", "piid": "41", "eiid": "0", "value": "2"},
                    localizationContents={"de": "Tank", "en": "Fill the tank. "},
                    sendTime="2026-12-25 01:59:17",
                ),
                "en-GB",
            ),
            [
                {
                    "id": "m1",
                    "text": "Fill the tank.",
                    "type": 0,
                    "sent_at": "2026-12-25T01:59:17+00:00",
                    "siid": "4",
                    "piid": "41",
                    "eiid": "0",
                    "value": "2",
                }
            ],
        )

    def test_unknown_shapes_are_kept(self):
        message = parse_messages(body(source=None, sendTime=None), "en")[0]
        self.assertEqual((message["id"], message["text"]), ("m1", ""))
        self.assertIsNone(message["sent_at"])

    def test_failure_is_not_an_empty_inbox(self):
        for bad in ({"code": 401}, {"code": 0, "data": None}, None):
            with self.assertRaises(ValueError):
                parse_messages(bad, "en")
        self.assertEqual(parse_messages({"code": 0, "data": {"content": []}}, "en"), [])


if __name__ == "__main__":
    unittest.main()
