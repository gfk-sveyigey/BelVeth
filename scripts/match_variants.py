"""Read Set 19.2 Simplified Chinese Collab tooltip evidence from native 720p replay."""
from dataclasses import dataclass, field
import json
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
PROFILE = json.loads((ROOT / 'data/match_variants/collab-heading.json').read_text(encoding="utf-8"))
HEADING = np.array([[bit == '1' for bit in row] for row in PROFILE['heading_mask']])
ROSTER = frozenset(
    unit['id'] for unit in json.loads((ROOT / 'data/roster/s19.json').read_text(encoding="utf-8"))['units']
)


@dataclass(frozen=True)
class FrameSource:
    bvid: str
    cid: int
    part: int
    pts_ms: int


@dataclass(frozen=True)
class Membership:
    unit_id: str
    source: FrameSource
    heading_score: float


def collab_heading(image: Image.Image) -> float:
    if image.size != (1280, 720):
        return 0.0
    image_mask = np.asarray(image.convert('RGB').crop((895, 118, 965, 174))).min(axis=2) > 150
    height, width = HEADING.shape
    score = 0.0
    for row in range(image_mask.shape[0] - height + 1):
        for col in range(image_mask.shape[1] - width + 1):
            window = image_mask[row:row + height, col:col + width]
            overlap = np.count_nonzero(window & HEADING)
            score = max(score, 2 * overlap / (np.count_nonzero(window) + np.count_nonzero(HEADING)))
    return score


@dataclass
class MatchVariants:
    """Owns positive match membership observations with explicit match boundaries."""

    match_id: str | None = field(default=None, init=False)
    patch: str | None = field(default=None, init=False)
    _members: dict[str, Membership] = field(default_factory=dict, init=False, repr=False)

    def start_match(self, match_id: str, patch: str) -> None:
        if not match_id:
            raise ValueError('A replay match ID is required')
        if match_id != self.match_id or patch != self.patch:
            self._members.clear()
        self.match_id = match_id
        self.patch = patch

    def observe_collab(
        self, match_id: str, source: FrameSource, image: Image.Image, *,
        reviewed_unit_id: str | None = None,
    ) -> Membership | None:
        """Accept a human-bound same-frame panel ID, never a visual ranking or a roster guess.

        The reviewer must read the selected unit's name and bind the open Collab
        tooltip to that unit's trait row, or read a named Collab roster entry.
        Bench panels can prove membership; they do not prove board presence.
        """
        if (not self.match_id or match_id != self.match_id or self.patch != PROFILE['patch']
                or reviewed_unit_id not in ROSTER or not source.bvid or source.cid <= 0
                or source.part <= 0 or source.pts_ms < 0):
            return None
        score = collab_heading(image)
        if score < 0.72:
            return None
        evidence = Membership(reviewed_unit_id, source, score)
        # Keep the first observed evidence for each source timeline.
        previous = self._members.get(reviewed_unit_id)
        if previous is None or (
            previous.source.cid == source.cid and source.pts_ms < previous.source.pts_ms
        ):
            self._members[reviewed_unit_id] = evidence
        return evidence

    def membership(self, match_id: str, unit_id: str) -> Membership | None:
        return self._members.get(unit_id) if match_id == self.match_id else None
