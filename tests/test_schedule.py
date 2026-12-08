import unittest
from datetime import datetime
from zoneinfo import ZoneInfo

from worker.processor import next_publish_slot, should_skip_existing_source

IST = ZoneInfo("Asia/Kolkata")

PROFILE = {
    "max_shorts_per_day": 3,
    "min_gap_hours": 4,
    "min_lead_minutes": 30,
    "slots_by_weekday": {
        "monday": ["10:00", "14:00", "18:00"],
        "tuesday": ["10:00", "14:00", "18:00"],
        "wednesday": ["10:00", "14:00", "18:00"],
        "thursday": ["10:00", "14:00", "18:00"],
        "friday": ["10:00", "14:00", "18:00"],
        "saturday": ["10:00", "14:00", "18:00"],
        "sunday": ["10:00", "14:00", "18:00"],
    },
    "blocked_slots": [],
}


def state_with_slots(*slots):
    return {
        "files": {
            f"clip-{i}": {
                "status": "scheduled",
                "youtube_publish_at": slot,
            }
            for i, slot in enumerate(slots)
        }
    }


class ExistingOutputStateTests(unittest.TestCase):
    def test_ready_record_skips_when_output_exists(self):
        previous = {
            "source_rev": "rev-1",
            "status": "ready_for_publish",
            "processed_path": "/Processed/clip.mp4",
        }
        self.assertTrue(should_skip_existing_source(previous, "rev-1", True))

    def test_ready_record_reprocesses_when_output_is_missing(self):
        previous = {
            "source_rev": "rev-1",
            "status": "ready_for_publish",
            "processed_path": "/Processed/clip.mp4",
        }
        self.assertFalse(should_skip_existing_source(previous, "rev-1", False))

    def test_ready_record_reprocesses_when_output_path_is_missing(self):
        previous = {"source_rev": "rev-1", "status": "ready_for_publish"}
        self.assertFalse(should_skip_existing_source(previous, "rev-1", False))

    def test_changed_source_revision_is_not_skipped(self):
        previous = {
            "source_rev": "rev-old",
            "status": "ready_for_publish",
            "processed_path": "/Processed/clip.mp4",
        }
        self.assertFalse(should_skip_existing_source(previous, "rev-new", True))

    def test_scheduled_source_is_not_reprocessed(self):
        previous = {"source_rev": "rev-1", "status": "scheduled"}
        self.assertTrue(should_skip_existing_source(previous, "rev-1", False))


class ScheduleTests(unittest.TestCase):
    def setUp(self):
        # Monday, 30 November 2026 at 09:00 IST.
        self.now = datetime(2026, 11, 30, 9, 0, tzinfo=IST)

    def test_first_clip_uses_first_daily_slot(self):
        result = next_publish_slot({"files": {}}, PROFILE, self.now)
        self.assertEqual(result, "2026-11-30T04:30:00Z")

    def test_existing_worker_posts_reserve_their_slots(self):
        state = state_with_slots(
            "2026-11-30T04:30:00Z",
            "2026-11-30T08:30:00Z",
        )
        result = next_publish_slot(state, PROFILE, self.now)
        self.assertEqual(result, "2026-11-30T12:30:00Z")

    def test_metricool_blocked_slot_is_skipped(self):
        profile = dict(PROFILE)
        profile["blocked_slots"] = ["2026-11-30T10:00:00+05:30"]
        result = next_publish_slot({"files": {}}, profile, self.now)
        self.assertEqual(result, "2026-11-30T08:30:00Z")

    def test_four_hour_spacing_respected_around_external_post(self):
        profile = dict(PROFILE)
        profile["blocked_slots"] = ["2026-11-30T12:00:00+05:30"]
        result = next_publish_slot({"files": {}}, profile, self.now)
        self.assertEqual(result, "2026-11-30T12:30:00Z")

    def test_three_posts_per_day_rolls_queue_to_next_day(self):
        state = state_with_slots(
            "2026-11-30T04:30:00Z",
            "2026-11-30T08:30:00Z",
            "2026-11-30T12:30:00Z",
        )
        result = next_publish_slot(state, PROFILE, self.now)
        self.assertEqual(result, "2026-12-01T04:30:00Z")


if __name__ == "__main__":
    unittest.main()
