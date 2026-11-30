# 200 份合成十段式眼科病历质控评测

> 本报告使用完全合成的资料模板评估确定性字段一致性规则。它不是临床验证、诊断准确率或对真实病历的性能承诺。预期标签由规则触发类型定义，结果用于回归检查。

- 病历总数：200（合规样例 100，对抗样例 100）
- 确定性质控规则：32 条
- Precision：100.00%
- Recall：100.00%
- F1：100.00%

## 混淆矩阵

| 标签 | 数量 |
|---|---:|
| TP | 103 |
| FP | 0 |
| FN | 0 |
| TN | 6297 |

矩阵以“病历 × 规则”作为一个二分类标签单元；阴性不代表患者无病，只表示该合成记录没有植入对应的文字矛盾。

## 逐类规则召回率

| 规则 ID | 规则 | 等级 | 阳性样例数 | 检出数 | Recall |
|---|---|---|---:|---:|---:|
| `conflict_laterality_exam` | 主诉与专科检查左右眼不一致 | Blocker | 4 | 4 | 100.00% |
| `conflict_laterality_diagnosis` | 主诉与初步诊断左右眼不一致 | Blocker | 4 | 4 | 100.00% |
| `conflict_laterality_orders` | 主诉与治疗医嘱左右眼不一致 | Blocker | 4 | 4 | 100.00% |
| `conflict_allergy_sulfa` | 磺胺类过敏与医嘱交叉核对 | Blocker | 4 | 4 | 100.00% |
| `conflict_allergy_penicillin` | β-内酰胺类过敏与医嘱交叉核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_allergy_quinolone` | 喹诺酮类过敏与医嘱交叉核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_allergy_atropine` | 散瞳剂过敏与医嘱交叉核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_iop_mydriasis` | 高眼压/闭角记录与散瞳医嘱核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_corneal_ulcer_steroid` | 角膜溃疡与激素类用药核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_asthma_timolol` | 哮喘史与噻吗洛尔医嘱核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_age_marital` | 年龄与婚育史记录核对 | Warning | 3 | 3 | 100.00% |
| `conflict_sex_pregnancy` | 性别登记与妊娠/分娩记录核对 | Warning | 3 | 3 | 100.00% |
| `conflict_diabetes_history` | 糖尿病病史与相关用药/检查核对 | Warning | 3 | 3 | 100.00% |
| `conflict_iop_numeric_normal` | 眼压数值与“正常”文字记录核对 | Blocker | 3 | 3 | 100.00% |
| `conflict_iop_out_of_range` | 眼压记录值的单位与录入核对 | Warning | 3 | 3 | 100.00% |
| `conflict_visual_acuity_normal` | 视力数值与“正常”文字记录核对 | Warning | 3 | 3 | 100.00% |
| `conflict_duration` | 主诉与现病史病程时长核对 | Warning | 3 | 3 | 100.00% |
| `conflict_exam_measurement` | 检查结论与已录入测量值核对 | Warning | 3 | 3 | 100.00% |
| `redflag_sudden_vision_loss` | 突发视力下降但未记录紧急评估安排 | Blocker | 3 | 3 | 100.00% |
| `redflag_retinal_detachment` | 飞蚊/闪光/幕状遮挡未记录眼底急查 | Blocker | 3 | 3 | 100.00% |
| `redflag_acute_angle_glaucoma` | 急性闭角表现未记录紧急评估安排 | Blocker | 3 | 3 | 100.00% |
| `redflag_chemical_injury` | 化学暴露未记录紧急眼科评估 | Blocker | 3 | 3 | 100.00% |
| `redflag_open_globe` | 开放伤疑点未记录紧急转诊 | Blocker | 3 | 3 | 100.00% |
| `redflag_corneal_ulcer` | 角膜溃疡未记录专科评估/复查安排 | Blocker | 3 | 3 | 100.00% |
| `redflag_contact_lens_red_eye` | 隐形眼镜相关红眼缺少角膜检查记录 | Warning | 3 | 3 | 100.00% |
| `missing_glaucoma_measurements` | 青光眼评估缺少眼压/视野/视盘记录 | Info | 3 | 3 | 100.00% |
| `missing_cataract_visual_acuity` | 白内障评估缺少视力记录 | Info | 3 | 3 | 100.00% |
| `missing_macular_oct` | 黄斑问题缺少 OCT/眼底影像记录 | Info | 3 | 3 | 100.00% |
| `missing_diabetic_retina_exam` | 糖尿病视网膜问题缺少眼底检查记录 | Info | 3 | 3 | 100.00% |
| `missing_uveitis_slit_lamp` | 葡萄膜炎记录缺少裂隙灯所见 | Info | 3 | 3 | 100.00% |
| `missing_floaters_fundus_exam` | 新发飞蚊/闪光缺少眼底周边检查记录 | Warning | 3 | 3 | 100.00% |
| `redflag_trauma_followup` | 眼外伤未记录专科复核或转诊安排 | Blocker | 6 | 6 | 100.00% |

## 复现

```powershell
python -m server.benchmarks.run_qc_eval
```

数据文件：`server/benchmarks/emr_qc_200.jsonl`。可用 `python -m server.benchmarks.build_emr_qc_200` 从固定模板重建。

规则只定位记录字段、报告可复核的文本冲突或缺项；所有提示均需专业人员核实。
