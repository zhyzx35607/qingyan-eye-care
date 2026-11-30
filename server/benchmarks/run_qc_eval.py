"""Evaluate deterministic EMR QC rules against the synthetic 200-case set."""
from __future__ import annotations

import argparse
import json
from collections import Counter
from pathlib import Path

from server.emr_qc import QC_RULE_CATALOG, detect_emr_conflicts

ROOT = Path(__file__).resolve().parents[2]
DATASET_PATH = Path(__file__).with_name('emr_qc_200.jsonl')
REPORT_PATH = ROOT / 'docs' / 'emr-qc-benchmark-200.md'


def load_dataset(path: Path = DATASET_PATH) -> list[dict]:
    return [json.loads(line) for line in path.read_text(encoding='utf-8').splitlines() if line.strip()]


def evaluate(records: list[dict]) -> dict:
    rules = [row[0] for row in QC_RULE_CATALOG]
    expected_positives: Counter[str] = Counter()
    predicted_positives: Counter[str] = Counter()
    true_positives: Counter[str] = Counter()
    tp = fp = fn = 0
    per_case = []
    for case in records:
        expected = set(case['expected_conflicts'])
        predicted = {item['rule_id'] for item in detect_emr_conflicts(case['record'])}
        unknown = predicted - set(rules)
        if unknown:
            raise ValueError(f"{case['id']} emitted unknown rules: {sorted(unknown)}")
        case_tp = expected & predicted
        case_fp = predicted - expected
        case_fn = expected - predicted
        tp += len(case_tp)
        fp += len(case_fp)
        fn += len(case_fn)
        for rule_id in expected:
            expected_positives[rule_id] += 1
        for rule_id in predicted:
            predicted_positives[rule_id] += 1
        for rule_id in case_tp:
            true_positives[rule_id] += 1
        per_case.append({'id': case['id'], 'expected': sorted(expected), 'predicted': sorted(predicted)})

    total_labels = len(records) * len(rules)
    tn = total_labels - tp - fp - fn
    precision = tp / (tp + fp) if tp + fp else 0.0
    recall = tp / (tp + fn) if tp + fn else 0.0
    f1 = 2 * precision * recall / (precision + recall) if precision + recall else 0.0
    rule_rows = [
        {
            'rule_id': rule_id,
            'title': title,
            'severity': severity,
            'support': expected_positives[rule_id],
            'detected': true_positives[rule_id],
            'recall': true_positives[rule_id] / expected_positives[rule_id] if expected_positives[rule_id] else None,
        }
        for rule_id, title, severity in QC_RULE_CATALOG
    ]
    return {
        'total_cases': len(records),
        'compliant_cases': sum(case['cohort'] == 'compliant' for case in records),
        'adversarial_cases': sum(case['cohort'] == 'adversarial' for case in records),
        'rule_count': len(rules),
        'precision': precision,
        'recall': recall,
        'f1': f1,
        'confusion': {'TP': tp, 'FP': fp, 'FN': fn, 'TN': tn},
        'rule_rows': rule_rows,
        'per_case': per_case,
        'expected_rule_positives': dict(expected_positives),
        'predicted_rule_positives': dict(predicted_positives),
    }


def render_report(result: dict) -> str:
    lines = [
        '# 200 份合成十段式眼科病历质控评测',
        '',
        '> 本报告使用完全合成的资料模板评估确定性字段一致性规则。它不是临床验证、诊断准确率或对真实病历的性能承诺。预期标签由规则触发类型定义，结果用于回归检查。',
        '',
        f"- 病历总数：{result['total_cases']}（合规样例 {result['compliant_cases']}，对抗样例 {result['adversarial_cases']}）",
        f"- 确定性质控规则：{result['rule_count']} 条",
        f"- Precision：{result['precision']:.2%}",
        f"- Recall：{result['recall']:.2%}",
        f"- F1：{result['f1']:.2%}",
        '',
        '## 混淆矩阵',
        '',
        '| 标签 | 数量 |',
        '|---|---:|',
        f"| TP | {result['confusion']['TP']} |",
        f"| FP | {result['confusion']['FP']} |",
        f"| FN | {result['confusion']['FN']} |",
        f"| TN | {result['confusion']['TN']} |",
        '',
        '矩阵以“病历 × 规则”作为一个二分类标签单元；阴性不代表患者无病，只表示该合成记录没有植入对应的文字矛盾。',
        '',
        '## 逐类规则召回率',
        '',
        '| 规则 ID | 规则 | 等级 | 阳性样例数 | 检出数 | Recall |',
        '|---|---|---|---:|---:|---:|',
    ]
    for row in result['rule_rows']:
        recall = 'N/A' if row['recall'] is None else f"{row['recall']:.2%}"
        lines.append(f"| `{row['rule_id']}` | {row['title']} | {row['severity']} | {row['support']} | {row['detected']} | {recall} |")
    lines.extend([
        '',
        '## 复现',
        '',
        '```powershell',
        'python -m server.benchmarks.run_qc_eval',
        '```',
        '',
        '数据文件：`server/benchmarks/emr_qc_200.jsonl`。可用 `python -m server.benchmarks.build_emr_qc_200` 从固定模板重建。',
        '',
        '规则只定位记录字段、报告可复核的文本冲突或缺项；所有提示均需专业人员核实。',
        '',
    ])
    return '\n'.join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dataset', type=Path, default=DATASET_PATH)
    parser.add_argument('--report', type=Path, default=REPORT_PATH)
    parser.add_argument('--min-precision', type=float, default=0.95)
    parser.add_argument('--min-recall', type=float, default=0.95)
    args = parser.parse_args()
    records = load_dataset(args.dataset)
    result = evaluate(records)
    if result['total_cases'] != 200 or result['compliant_cases'] != 100 or result['adversarial_cases'] != 100:
        raise SystemExit('Dataset must contain exactly 100 compliant and 100 adversarial synthetic cases.')
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(render_report(result), encoding='utf-8')
    print(f"Cases: {result['total_cases']} ({result['compliant_cases']} compliant, {result['adversarial_cases']} adversarial)")
    print(f"Rules: {result['rule_count']}; Precision {result['precision']:.2%}; Recall {result['recall']:.2%}; F1 {result['f1']:.2%}")
    print('Confusion:', json.dumps(result['confusion'], ensure_ascii=False, sort_keys=True))
    print(f'Report: {args.report}')
    for row in result['rule_rows']:
        recall = 'N/A' if row['recall'] is None else f"{row['recall']:.2%}"
        print(f"{row['rule_id']}: {row['detected']}/{row['support']} recall={recall}")
    return int(result['precision'] < args.min_precision or result['recall'] < args.min_recall)


if __name__ == '__main__':
    raise SystemExit(main())
