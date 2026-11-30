"""Conservative extraction of explicitly labelled IOP and visual-acuity values."""
from __future__ import annotations

import re
from collections import defaultdict


_SIDE_NAMES = {
    'left': r'(?:左眼|左侧|(?<![A-Za-z])OS(?![A-Za-z]))',
    'right': r'(?:右眼|右侧|(?<![A-Za-z])OD(?![A-Za-z]))',
}
_VALUE = r'(\d{1,3}(?:\.\d+)?)'
_BREAK = r'[^，,；;。\n]{0,24}'


def _labelled_values(text: str, label: str, minimum: float, maximum: float) -> dict[str, float]:
    values: dict[str, float] = {}
    for side, side_pattern in _SIDE_NAMES.items():
        patterns = (
            rf'{side_pattern}{_BREAK}?(?:{label})\s*[:：]?\s*{_VALUE}',
            rf'(?:{label})\s*[:：]?{_BREAK}?{side_pattern}\s*[:：]?\s*{_VALUE}',
        )
        matches = [
            float(match.group(1))
            for pattern in patterns
            for match in re.finditer(pattern, text, re.IGNORECASE)
        ]
        valid = [value for value in matches if minimum <= value <= maximum]
        if valid:
            values[side] = valid[-1]
    return values


def extract_visit_measurements(examination: str) -> dict:
    """Parse only values that are explicitly labelled and plausibly numeric."""
    text = examination or ''
    acuity = _labelled_values(text, r'视力|BCVA|VA', 0.01, 2.5)
    pressure = _labelled_values(text, r'眼压|IOP', 1, 80)
    return {
        'visual_acuity_decimal': acuity,
        'iop_mm_hg': pressure,
        'source_field': 'examination',
    }


def build_patient_timelines(cases: list[dict], patient_name: str | None = None, limit: int = 5) -> dict:
    """Group already owner-filtered case rows into visit series."""
    grouped: dict[str, list[dict]] = defaultdict(list)
    target = patient_name.strip().casefold() if patient_name else None
    for case in cases:
        name = str(case.get('patient_name', '')).strip()
        if not name or (target and name.casefold() != target):
            continue
        grouped[name].append({
            'case_id': case['id'],
            'created_at': case.get('created_at'),
            'measurements': extract_visit_measurements(str(case.get('examination', '') or '')),
        })

    patients = []
    for name, visits in sorted(
        grouped.items(),
        key=lambda entry: max(str(visit.get('created_at') or '') for visit in entry[1]),
        reverse=True,
    )[:limit]:
        visits.sort(key=lambda visit: (str(visit.get('created_at') or ''), visit['case_id']))
        patients.append({'patient_name': name, 'visits': visits[-12:]})
    return {
        'patients': patients,
        'notice': '趋势只展示检查记录中明确标注的数值，不补值、不推断病情；不同检查方法和矫正状态可能不可直接比较。',
    }
