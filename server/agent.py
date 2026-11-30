"""Owner-isolated, resumable 10-section ophthalmic record agent with bounded tools,
HPO phenotype standardization, curated evidence search, contradiction QC, and per-item human approval.
"""
from __future__ import annotations

import asyncio
from copy import deepcopy
import json
from pathlib import Path
import re

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, field_validator

try:
    from .clinical_knowledge import extract_phenotypes, search_curated_references
    from .database import digest, new_id, now
    from .records import DraftInput, detect_clinical_conflicts, parsed_age, review_record
    from .services import ProviderError, analyze_images
    from .agent_provider import choose_tool, compose_sections, validate_sections, TOOL_TITLES, SECTION_NAMES
except ImportError:
    from clinical_knowledge import extract_phenotypes, search_curated_references
    from database import digest, new_id, now
    from records import DraftInput, detect_clinical_conflicts, parsed_age, review_record
    from services import ProviderError, analyze_images
    from agent_provider import choose_tool, compose_sections, validate_sections, TOOL_TITLES, SECTION_NAMES

MAX_ADVANCES = 24
MAX_RETRIES = 3
LABELS = {
    'chief_complaint': '主诉',
    'present_illness': '现病史',
    'past_history': '既往史',
    'personal_marital_history': '个人史与婚育史',
    'allergy_medication_history': '过敏与用药史',
    'ophthalmic_examination': '眼科专科检查',
    'auxiliary_examination': '辅助检查与影像摘要',
    'preliminary_diagnosis': '初步诊断与评估方向',
    'treatment_medical_orders': '治疗方案与医嘱建议',
    'follow_up_plan': '随访计划',
}


class CreateRun(BaseModel):
    model_config = ConfigDict(extra='forbid')
    goal: str = Field(min_length=2, max_length=1000)
    record: DraftInput

    @field_validator('goal')
    @classmethod
    def trim_goal(cls, value):
        if len(value.strip()) < 2:
            raise ValueError('请填写任务目标')
        return value.strip()


class VersionInput(BaseModel):
    model_config = ConfigDict(extra='forbid')
    version: int = Field(ge=1, strict=True)


class RecordInput(VersionInput):
    record: DraftInput


class DraftEdit(VersionInput):
    sections: dict[str, str]
    confirmed_conflicts: list[str] | None = Field(default=None, max_length=20)


class ConfirmInput(VersionInput):
    draft_hash: str = Field(min_length=64, max_length=64, pattern=r'^[a-f0-9]{64}$')
    confirmed_conflicts: list[str] | None = Field(default=None, max_length=20)


def artifact_hash(artifact):
    payload = {
        'sections': artifact.get('sections', {}),
        'sources': artifact.get('sources', []),
        'quality': {
            'missing': artifact.get('quality', {}).get('missing', []),
            'warnings': artifact.get('quality', {}).get('warnings', []),
        },
    }
    return digest(json.dumps(payload, sort_keys=True, ensure_ascii=False))


def provider_fingerprint(active, defaults):
    return digest(json.dumps([
        active.mode,
        active.ai_base_url,
        active.ai_model,
        active.ai_api_key,
        defaults.mode,
        defaults.image_api_url,
        defaults.image_api_key,
    ]))


def plan_for(record, analysis):
    return [
        {
            'tool': tool,
            'title': title,
            'status': 'skipped'
            if tool == 'analyze_images' and (not record['image_ids'] or analysis)
            else 'pending',
        }
        for tool, title in TOOL_TITLES.items()
    ]


def quality(sections, record, analysis, references, confirmed_ids=None):
    missing = [
        label
        for key, label in [
            ('history', '既往病史'),
            ('personal_marital_history', '个人史与婚育史'),
            ('allergy_medication_history', '过敏与用药史'),
            ('examination', '眼科专科检查'),
            ('supplement', '补充问诊'),
        ]
        if not str(record.get(key, '')).strip()
    ]
    warnings = ['十段式专科草稿需医师逐项人工核对；资料完整不代表医学结论正确。']
    if analysis and analysis.get('mode') == 'demo':
        warnings.append('图像分析为演示样例，不可作为医学证据。')
    if not references:
        warnings.append('本次资料检索无匹配结果，未引用外部参考条目。')
    if re.search(r'确诊|诊断为|处方|服用\s*\d|\d+(?:\.\d+)?\s*%', '\n'.join(sections.values())):
        warnings.append('草稿含诊断、用药或百分比表述，请逐项核对来源并删除未经证实的内容。')

    conflicts = detect_clinical_conflicts(record, sections)
    confirmed_set = set(confirmed_ids if confirmed_ids is not None else (record.get('confirmed_conflicts') or []))
    for item in conflicts:
        item['confirmed'] = item['id'] in confirmed_set
    if conflicts:
        unconfirmed = sum(not c['confirmed'] for c in conflicts)
        warnings.append(
            f'检测到 {len(conflicts)} 项前后一致性矛盾提示（{unconfirmed} 项待确认），归档前须由医师逐条确认。'
        )
    filled_count = sum(
        1 for v in sections.values()
        if v.strip() and not re.search(r'^未提供|^暂未补充|待医师核实|待核实', v.strip())
    )
    score = round(filled_count / max(len(SECTION_NAMES), 1) * 100)
    return {
        'score': score,
        'missing': missing,
        'warnings': warnings,
        'conflicts': conflicts,
        'confirmed_conflicts': sorted(c['id'] for c in conflicts if c['confirmed']),
        'unconfirmed_conflict_count': sum(not c['confirmed'] for c in conflicts),
    }


def _demo_sections(record: dict, phenotypes: list[dict], analysis: dict | None, ref_summary: str) -> dict[str, str]:
    pheno_text = (
        '；提取标准表型：' + '、'.join(f"{p['label']}({p['hpo_id']})" for p in phenotypes[:4])
        if phenotypes else ''
    )
    aux_parts = []
    if record.get('auxiliary_examination', '').strip():
        aux_parts.append(record['auxiliary_examination'].strip())
    if analysis:
        aux_parts.append(f"关联影像分析（{analysis.get('mode', 'demo')}）：{analysis.get('summary', '')}")
    elif record.get('image_ids'):
        aux_parts.append(f"已上传 {len(record['image_ids'])} 张眼科影像，待完成分析。")
    else:
        aux_parts.append('暂未关联眼底彩照或 OCT 影像结果。')

    diag_seed = record.get('disease', '').strip() or '待眼科医师面诊评估'
    return {
        'chief_complaint': record['symptoms'].strip() + pheno_text,
        'present_illness': (
            record.get('present_illness', '').strip()
            or record.get('supplement', '').strip()
            or '未提供补充现病史，请核对症状起始时间、持续情况、诱因及左右眼别。'
        ),
        'past_history': record.get('history', '').strip() or '未提供既往全身慢性病及眼部手术外伤史（未填写不代表否认）。',
        'personal_marital_history': (
            record.get('personal_marital_history', '').strip()
            or '未提供个人用眼习惯、吸烟饮酒史及婚育史，待门诊核实。'
        ),
        'allergy_medication_history': (
            record.get('allergy_medication_history', '').strip()
            or '未单独提供药物过敏史与当前滴眼液/全身用药记录，开具医嘱前须当面核实。'
        ),
        'ophthalmic_examination': (
            record.get('examination', '').strip()
            or '未提供裸眼/矫正视力、眼压（mmHg）、屈光度及裂隙灯/散瞳眼底检查记录。'
        ),
        'auxiliary_examination': ' '.join(aux_parts),
        'preliminary_diagnosis': (
            f'评估方向：{diag_seed}。本草稿仅整理已提交资料，不生成确定性临床诊断。'
            + ('（含循证参考：' + ref_summary[:120] + '）' if ref_summary else '')
        ),
        'treatment_medical_orders': (
            record.get('treatment_medical_orders', '').strip()
            or '建议完善专科检查后由接诊医师制定个体化治疗方案与用药医嘱；系统不自动开具处方剂量。'
        ),
        'follow_up_plan': (
            record.get('follow_up_plan', '').strip()
            or '请核对以上十段病历资料与一致性提示；若出现突发视力骤降、剧烈眼胀痛或幕状视野遮挡，立即急诊复诊。'
        ),
    }


def _enrich_sections_compat(sections: dict[str, str]) -> dict[str, str]:
    return {k: sections[k] for k in SECTION_NAMES}


class AgentStore:
    def __init__(self, db, drafts, models, image_records, settings, knowledge_path=None):
        self.db, self.drafts, self.models = db, drafts, models
        self.image_records, self.settings = image_records, settings
        self.knowledge_path = Path(knowledge_path or Path(__file__).with_name('agent_knowledge.json'))
        for row in db.all("SELECT * FROM agent_runs WHERE status='running'"):
            run = self._decode(row)
            run['status'], run['error'] = 'failed', '服务重启中断了执行，请检查后重试；未完成工具不会被标为成功。'
            for step in run['plan']:
                if step['status'] == 'running':
                    step['status'] = 'failed'
            self._save(run, row['version'], [('tool_failed', '', '执行中断', '', '服务重启，等待人工重试')])

    def _row(self, run_id, owner_id, conn=None):
        sql = 'SELECT * FROM agent_runs WHERE id=? AND owner_id=?'
        row = conn.execute(sql, (run_id, owner_id)).fetchone() if conn else self.db.one(sql, (run_id, owner_id))
        if not row:
            raise HTTPException(404, '任务不存在或无权访问。')
        return dict(row)

    @staticmethod
    def _decode(row):
        data = json.loads(row['data'])
        if data.get('artifact') and isinstance(data['artifact'].get('sections'), dict):
            try:
                data['artifact']['sections'] = validate_sections(data['artifact']['sections'])
            except ProviderError:
                pass
        return {
            **data,
            'id': row['id'],
            '_owner_id': row['owner_id'],
            'status': row['status'],
            'version': row['version'],
            'created_at': row['created_at'],
            'updated_at': row['updated_at'],
        }

    def get(self, run_id, owner_id):
        return self._decode(self._row(run_id, owner_id))

    def events(self, run_id, owner_id, after=0):
        self._row(run_id, owner_id)
        return [json.loads(r['data']) for r in self.db.all('SELECT data FROM agent_events WHERE run_id=? AND seq>? ORDER BY seq', (run_id, after))]

    def public(self, run, include_events=True):
        result = {k: v for k, v in run.items() if not k.startswith('_')}
        result['phenotypes'] = run.get('_phenotypes', [])
        result['reference_summary'] = run.get('_reference_summary', '')
        if include_events:
            result['events'] = self.events(run['id'], run['_owner_id'])
        return result

    @staticmethod
    def _event(conn, run, event):
        event_type, tool, title, input_summary, output_summary = event
        seq = conn.execute('SELECT COALESCE(MAX(seq),0)+1 FROM agent_events WHERE run_id=?', (run['id'],)).fetchone()[0]
        value = {
            'seq': seq,
            'type': event_type,
            'tool': tool,
            'title': title,
            'status': run['status'],
            'input_summary': input_summary[:500],
            'output_summary': output_summary[:1000],
            'created_at': now(),
        }
        conn.execute('INSERT INTO agent_events(run_id,seq,data) VALUES (?,?,?)', (run['id'], seq, json.dumps(value, ensure_ascii=False)))

    def _save(self, run, expected, events=()):
        with self.db.connection() as conn:
            conn.execute('BEGIN IMMEDIATE')
            row = self._row(run['id'], run['_owner_id'], conn)
            if row['version'] != expected:
                raise HTTPException(409, '任务已更新，请重新读取后操作。')
            run['version'], run['updated_at'] = expected + 1, now()
            conn.execute(
                'UPDATE agent_runs SET status=?,version=?,data=?,updated_at=? WHERE id=?',
                (run['status'], run['version'], json.dumps(run, ensure_ascii=False), run['updated_at'], run['id']),
            )
            for event in events:
                self._event(conn, run, event)
        return run

    def checked(self, run_id, owner, version, statuses):
        run = self.get(run_id, owner)
        if run['version'] != version:
            raise HTTPException(409, '任务已更新，请重新读取后操作。')
        if run['status'] not in statuses:
            raise HTTPException(409, '当前任务状态不支持此操作。')
        return run

    def create(self, body, owner):
        record, _, linked = self.drafts.normalize(body.record.model_dump(), owner)
        active = self.models.effective(owner)
        analysis = linked.get('analysis') if linked else None
        run = {
            'id': new_id(),
            '_owner_id': owner,
            'goal': body.goal,
            'record': record,
            'status': 'ready',
            'version': 1,
            'mode': 'live' if active.ai_configured or active.mode == 'live' else 'demo',
            'planner_mode': 'model' if active.ai_configured or active.mode == 'live' else 'demo',
            'plan': plan_for(record, analysis),
            'questions': [],
            'artifact': None,
            'draft_hash': None,
            'report_id': None,
            'error': None,
            'created_at': now(),
            'updated_at': now(),
            '_analysis': analysis,
            '_phenotypes': [],
            '_references': [],
            '_reference_summary': '',
            '_review': None,
            '_advances': 0,
            '_retries': 0,
            '_provider_fingerprint': provider_fingerprint(active, self.settings),
        }
        with self.db.connection() as conn:
            conn.execute(
                'INSERT INTO agent_runs(id,owner_id,status,version,data,created_at,updated_at) VALUES (?,?,?,?,?,?,?)',
                (run['id'], owner, run['status'], 1, json.dumps(run, ensure_ascii=False), run['created_at'], run['updated_at']),
            )
            self._event(
                conn,
                run,
                (
                    'run_created',
                    '',
                    '任务已建立',
                    f'目标：{body.goal[:100]}',
                    '已冻结资料快照；规则演示规划。' if run['planner_mode'] == 'demo' else '已冻结资料快照；使用已配置模型选择工具。',
                ),
            )
        return run

    def available(self, run):
        statuses = {s['tool']: s['status'] for s in run['plan']}
        def done(name):
            return statuses.get(name, 'skipped') in ('completed', 'skipped')

        if not done('check_record'):
            return ['check_record']
        if 'extract_phenotypes' in statuses and not done('extract_phenotypes'):
            return ['extract_phenotypes']
        choices = [name for name in ('analyze_images', 'search_reference') if not done(name)]
        if choices:
            return choices
        if not done('compose_record'):
            return ['compose_record']
        return ['quality_check'] if not done('quality_check') else []

    def search_bundle(self, query: str) -> dict:
        return search_curated_references(self.knowledge_path, query, limit=4)

    def search(self, query: str) -> list[dict]:
        return self.search_bundle(query)['items']

    async def execute(self, tool, args, run, active):
        record = run['record']
        if tool == 'check_record':
            self.drafts.normalize(record, run['_owner_id'])
            run['_review'] = review_record(record, run['_analysis'])
            hard = {
                'patient_name': '请填写本次患者姓名。',
                'age_text': '请填写0至120岁的整数年龄。',
                'symptoms': '请填写至少两个字的主诉。',
            }
            run['questions'] = [
                {'field': i['field'], 'label': i['label'], 'question': hard[i['field']]}
                for i in run['_review']['items']
                if i['field'] in hard and i['status'] != 'recorded'
            ]
            if run['questions']:
                run['status'] = 'waiting_input'
            return f"检查完成，{len(run['questions'])} 项必填资料待补充。"
        if tool == 'extract_phenotypes':
            clinical_text = ' '.join(
                str(record.get(k, ''))
                for k in ('symptoms', 'present_illness', 'examination', 'supplement', 'disease')
            )
            run['_phenotypes'] = extract_phenotypes(clinical_text)
            if not run['_phenotypes']:
                return '未识别到预设标准眼科表型术语，将保留患者原始表述。'
            tags = '、'.join(f"{p['label']}({p['hpo_id']})" for p in run['_phenotypes'][:5])
            return f"标准化提取 {len(run['_phenotypes'])} 项眼科表型：{tags}。"
        if tool == 'analyze_images':
            case = {**record, 'age': parsed_age(record['age_text'])}
            run['_analysis'] = await analyze_images(self.settings, case, self.image_records(record['image_ids'], run['_owner_id']))
            return '图像服务返回结果，来源：' + run['_analysis']['mode']
        if tool == 'search_reference':
            query = args.get('query', f"{run['goal']} {record['symptoms']} {record.get('disease', '')}".strip())
            bundle = self.search_bundle(query)
            run['_references'] = bundle['items']
            run['_reference_summary'] = bundle['summary']
            return f"本地循证库 BM25 匹配 {len(run['_references'])} 条；{bundle['summary'][:120]}"
        if tool == 'compose_record':
            if run['planner_mode'] == 'model':
                sections = await compose_sections(active, run)
            else:
                sections = _demo_sections(
                    record,
                    run.get('_phenotypes', []),
                    run.get('_analysis'),
                    run.get('_reference_summary', ''),
                )
            sources = [
                {
                    'id': 'user_input',
                    'title': '本次录入资料',
                    'kind': 'user_input',
                    'detail': '用户提交的资料快照，尚未核实医学真实性。',
                }
            ]
            if run.get('_phenotypes'):
                sources.append({
                    'id': 'hpo_phenotypes',
                    'title': '眼科表型标准化映射',
                    'kind': 'local_hpo',
                    'detail': '；'.join(f"{p['label']}（{p['hpo_id']}，原词：{p['matched_term']}）" for p in run['_phenotypes']),
                })
            if record['image_ids']:
                sources.append({
                    'id': 'uploads',
                    'title': '关联图像',
                    'kind': 'uploaded_files',
                    'detail': f"当前账户上传 {len(record['image_ids'])} 张图像。",
                })
            if run['_analysis']:
                sources.append({
                    'id': 'analysis',
                    'title': '图像分析来源',
                    'kind': 'image_service' if run['_analysis']['mode'] == 'live' else 'local_demo',
                    'detail': run['_analysis']['summary'][:1600],
                })
            sources.extend(run['_references'])
            sources.append({
                'id': 'composition',
                'title': '草稿整理来源',
                'kind': 'text_model' if run['planner_mode'] == 'model' else 'local_template',
                'detail': '模型整理结果，待人工复核。' if run['planner_mode'] == 'model' else '十段式规则模板整理，未调用真实模型。',
            })
            run['artifact'] = {
                'sections': _enrich_sections_compat(validate_sections(sections)),
                'sources': sources,
                'quality': {'score': 100, 'missing': [], 'warnings': [], 'conflicts': [], 'confirmed_conflicts': [], 'unconfirmed_conflict_count': 0},
            }
            return '已生成十段式眼科结构化病历草稿，尚未归档。'
        if tool == 'quality_check':
            run['artifact']['quality'] = quality(
                run['artifact']['sections'],
                record,
                run['_analysis'],
                run['_references'],
                record.get('confirmed_conflicts'),
            )
            run['draft_hash'] = artifact_hash(run['artifact'])
            run['status'] = 'waiting_review'
            unconf = run['artifact']['quality']['unconfirmed_conflict_count']
            return (
                f'质量与一致性检查完成（发现 {unconf} 项待确认矛盾提示），等待医师人工核对确认后归档。'
                if unconf else '质量与一致性检查完成，等待人工修改并确认归档。'
            )
        raise ProviderError('未知工具。')

    async def advance(self, run_id, owner, version):
        run = self.checked(run_id, owner, version, {'ready'})
        if run['_advances'] >= MAX_ADVANCES:
            raise HTTPException(409, '任务已达到最大执行次数，请新建任务。')
        run['status'], run['error'] = 'running', None
        run['_advances'] += 1
        self._save(run, version, [('planning_started', '', '选择下一步', '仅允许满足前置条件的工具', '开始本次推进')])
        lease = run['version']
        tool = ''
        try:
            allowed = self.available(run)
            if not allowed:
                raise ProviderError('没有可执行的步骤。')
            active = self.models.effective(owner)
            if provider_fingerprint(active, self.settings) != run['_provider_fingerprint']:
                raise ProviderError('模型或图像服务配置已改变，请新建任务以保持本次来源一致。')
            if run['planner_mode'] == 'model':
                tool, args = await choose_tool(active, run, allowed)
            else:
                tool, args = allowed[0], {}
            if tool not in allowed:
                raise ProviderError('所选工具不满足前置条件。')
            latest = self.get(run_id, owner)
            if latest['status'] != 'running' or latest['version'] != lease:
                return latest
            step = next(s for s in run['plan'] if s['tool'] == tool)
            step['status'] = 'running'
            self._save(
                run,
                lease,
                [('tool_started', tool, step['title'], f"使用资料快照；关联图像 {len(run['record']['image_ids'])} 张", '执行中')],
            )
            lease = run['version']
            output = await self.execute(tool, args, run, active)
            if provider_fingerprint(self.models.effective(owner), self.settings) != run['_provider_fingerprint']:
                raise ProviderError('执行期间服务配置已改变，结果未采用，请新建任务。')
            latest = self.get(run_id, owner)
            if latest['status'] != 'running' or latest['version'] != lease:
                return latest
            step['status'] = 'completed'
            if run['status'] == 'running':
                run['status'] = 'ready'
            if run['_analysis'] and (run['_analysis']['mode'] == 'demo') != (run['planner_mode'] == 'demo'):
                run['mode'] = 'mixed'
            events = [('tool_completed', tool, step['title'], '', output)]
            if run['status'] in ('waiting_input', 'waiting_review'):
                events.append((run['status'], tool, '等待补充' if run['status'] == 'waiting_input' else '等待人工确认', '', output))
            return self._save(run, lease, events)
        except asyncio.CancelledError:
            latest = self.get(run_id, owner)
            if latest['status'] == 'running' and latest['version'] == lease:
                latest['status'], latest['error'] = 'failed', '执行请求被中断，请重试。'
                for step in latest['plan']:
                    if step['status'] == 'running':
                        step['status'] = 'failed'
                self._save(latest, lease, [('tool_failed', tool, '执行中断', '', latest['error'])])
            raise
        except Exception as exc:
            latest = self.get(run_id, owner)
            if latest['status'] != 'running' or latest['version'] != lease:
                return latest
            message = str(exc) if isinstance(exc, ProviderError) else '工具执行失败，资料或服务状态已变化，请检查后重试。'
            latest['status'], latest['error'] = 'failed', message[:500]
            for step in latest['plan']:
                if step['status'] == 'running':
                    step['status'] = 'failed'
            return self._save(latest, lease, [('tool_failed', tool, '工具执行失败', '', latest['error'])])

    def supply(self, run_id, owner, body):
        run = self.checked(run_id, owner, body.version, {'waiting_input'})
        record, _, linked = self.drafts.normalize(body.record.model_dump(), owner)
        run.update(
            record=record,
            _analysis=linked.get('analysis') if linked else None,
            _phenotypes=[],
            _references=[],
            _reference_summary='',
            _review=None,
            artifact=None,
            draft_hash=None,
            questions=[],
            error=None,
            status='ready',
        )
        run['plan'] = plan_for(record, run['_analysis'])
        return self._save(run, body.version, [('input_updated', '', '补充资料已保存', '替换输入快照', '旧检查与草稿失效，将重新执行')])

    def edit(self, run_id, owner, body):
        run = self.checked(run_id, owner, body.version, {'waiting_review'})
        try:
            sections = validate_sections(body.sections)
        except ProviderError as exc:
            raise HTTPException(422, str(exc))
        confirmed = body.confirmed_conflicts
        if confirmed is None:
            confirmed = run['artifact'].get('quality', {}).get('confirmed_conflicts', [])
        run['artifact']['sections'] = sections
        run['artifact']['quality'] = quality(
            sections,
            run['record'],
            run['_analysis'],
            run['_references'],
            confirmed,
        )
        run['draft_hash'] = artifact_hash(run['artifact'])
        return self._save(run, body.version, [('draft_updated', '', '人工修改草稿', '十段式专科草稿', '已更新内容摘要、矛盾核对状态与质量提示')])

    def cancel(self, run_id, owner, version):
        run = self.checked(run_id, owner, version, {'ready', 'running', 'waiting_input', 'waiting_review', 'failed'})
        run['status'] = 'cancelled'
        for step in run['plan']:
            if step['status'] == 'running':
                step['status'] = 'pending'
        return self._save(run, version, [('run_cancelled', '', '任务已取消', '', '后续步骤停止；迟到工具结果不写入')])

    def retry(self, run_id, owner, version):
        run = self.checked(run_id, owner, version, {'failed'})
        if run['_retries'] >= MAX_RETRIES or run['_advances'] >= MAX_ADVANCES:
            raise HTTPException(409, '已达到重试上限，请新建任务。')
        run['_retries'] += 1
        run['status'], run['error'] = 'ready', None
        for step in run['plan']:
            if step['status'] == 'failed':
                step['status'] = 'pending'
        return self._save(run, version, [('run_retried', '', '准备重试', '', '保留历史事件，从失败步骤继续')])

    def confirm(self, run_id, owner, body):
        with self.db.connection() as conn:
            conn.execute('BEGIN IMMEDIATE')
            run = self._decode(self._row(run_id, owner, conn))
            if run['status'] == 'completed' and run['draft_hash'] == body.draft_hash:
                return run
            if run['version'] != body.version or run['status'] != 'waiting_review' or run['draft_hash'] != body.draft_hash:
                raise HTTPException(409, '草稿或任务已更新，请重新查看后确认。')
            for image_id in run['record']['image_ids']:
                if not conn.execute('SELECT id FROM uploads WHERE id=? AND owner_id=?', (image_id, owner)).fetchone():
                    raise HTTPException(404, '关联图像不存在或无权访问。')
            record = run['record']
            if not record['patient_name'].strip() or parsed_age(record['age_text']) is None or len(record['symptoms'].strip()) < 2:
                raise HTTPException(409, '必填资料不完整，无法归档。')

            artifact = deepcopy(run['artifact'])
            existing_confirmed = set(artifact.get('quality', {}).get('confirmed_conflicts') or [])
            if body.confirmed_conflicts is not None:
                existing_confirmed |= set(body.confirmed_conflicts)
            active_conflicts = artifact.get('quality', {}).get('conflicts') or detect_clinical_conflicts(record, artifact['sections'])
            unconfirmed = [c for c in active_conflicts if c['id'] not in existing_confirmed]
            if unconfirmed:
                conn.rollback()
                raise HTTPException(
                    409,
                    f"尚有 {len(unconfirmed)} 项临床矛盾提示未经医师人工逐条确认（如：{unconfirmed[0]['title']}），请先勾选确认或修改草稿后再归档。",
                )
            for c in active_conflicts:
                c['confirmed'] = True
            artifact['quality']['conflicts'] = active_conflicts
            artifact['quality']['confirmed_conflicts'] = sorted(c['id'] for c in active_conflicts)
            artifact['quality']['unconfirmed_conflict_count'] = 0

            timestamp, case_id, report_id = now(), new_id(), new_id()
            case = {k: record[k] for k in ('patient_name', 'sex', 'symptoms', 'history', 'examination', 'image_ids')}
            case.update(id=case_id, age=parsed_age(record['age_text']), analysis=run['_analysis'], created_at=timestamp)
            conn.execute(
                'INSERT INTO cases(id,owner_id,data,created_at) VALUES (?,?,?,?)',
                (case_id, owner, json.dumps(case, ensure_ascii=False), timestamp),
            )
            markdown = '# 清眼 Agent 专科病历资料整理报告\n\n**医师人工确认的十段式资料草稿 · 非自动医学确诊**\n\n'
            markdown += f"患者：{record['patient_name']}　年龄：{record['age_text']}　性别：{record['sex']}\n\n来源模式：{run['mode']}\n\n"
            markdown += '\n\n'.join('## ' + LABELS[k] + '\n\n' + artifact['sections'][k] for k in SECTION_NAMES)
            markdown += '\n\n## 参考来源\n\n' + '\n'.join(
                '- ' + s['title'] + '：' + s['detail'] + (' ' + s['url'] if s.get('url') else '')
                for s in artifact['sources']
            )
            qc_lines = ['- ' + v for v in artifact['quality']['missing'] + artifact['quality']['warnings']]
            for c in active_conflicts:
                qc_lines.append(f"- [医师已确认] {c['title']}：{c['detail']}")
            markdown += '\n\n## 核对提示\n\n' + '\n'.join(qc_lines)
            report = {
                'id': report_id,
                'case_id': case_id,
                'created_at': timestamp,
                'schema_version': 3,
                'title': record['patient_name'] + ' · Agent 资料整理报告',
                'patient_name': record['patient_name'],
                'case_snapshot': {
                    **case,
                    **record,
                    'age': parsed_age(record['age_text']),
                    'age_text': record['age_text'],
                    'sections': artifact['sections'],
                },
                'mode': run['mode'],
                'summary': artifact['sections']['preliminary_diagnosis'],
                'markdown': markdown,
                'sections': artifact['sections'],
                'sources': artifact['sources'],
                'quality': artifact['quality'],
                'phenotypes': run.get('_phenotypes', []),
                'agent_run_id': run_id,
                'draft_hash': run['draft_hash'],
                'human_confirmed_at': timestamp,
                'confirmed_conflicts': artifact['quality']['confirmed_conflicts'],
                'review': review_record(record, run['_analysis'], 'live' if run['planner_mode'] == 'model' else 'demo'),
            }
            conn.execute(
                'INSERT INTO reports(id,owner_id,case_id,data,created_at) VALUES (?,?,?,?,?)',
                (report_id, owner, case_id, json.dumps(report, ensure_ascii=False), timestamp),
            )
            run['artifact'] = artifact
            run.update(status='completed', report_id=report_id, version=run['version'] + 1, updated_at=timestamp)
            conn.execute(
                'UPDATE agent_runs SET status=?,version=?,data=?,updated_at=? WHERE id=?',
                (run['status'], run['version'], json.dumps(run, ensure_ascii=False), timestamp, run_id),
            )
            self._event(conn, run, ('report_confirmed', '', '人工确认并归档', '已逐条确认草稿与矛盾质控', '十段式报告已保存，可在报告档案查看和导出'))
        return run


def install_agent(app, db, drafts, models, image_records, settings, user):
    store = AgentStore(db, drafts, models, image_records, settings)
    app.state.agent = store
    router = APIRouter(prefix='/api/agent')

    @router.get('/runs')
    def listing(account=Depends(user)):
        return [store.public(store._decode(r), False) for r in db.all('SELECT * FROM agent_runs WHERE owner_id=? ORDER BY updated_at DESC,id', (account['id'],))]

    @router.post('/runs', status_code=201)
    def create(body: CreateRun, account=Depends(user)):
        return store.public(store.create(body, account['id']))

    @router.get('/runs/{run_id}')
    def detail(run_id: str, account=Depends(user)):
        return store.public(store.get(run_id, account['id']))

    @router.get('/runs/{run_id}/events')
    def events(run_id: str, after: int = Query(default=0, ge=0), account=Depends(user)):
        return store.events(run_id, account['id'], after)

    @router.post('/runs/{run_id}/advance')
    async def advance(run_id: str, body: VersionInput, account=Depends(user)):
        return store.public(await store.advance(run_id, account['id'], body.version))

    @router.post('/runs/{run_id}/input')
    def supply(run_id: str, body: RecordInput, account=Depends(user)):
        return store.public(store.supply(run_id, account['id'], body))

    @router.patch('/runs/{run_id}/draft')
    def edit(run_id: str, body: DraftEdit, account=Depends(user)):
        return store.public(store.edit(run_id, account['id'], body))

    @router.post('/runs/{run_id}/cancel')
    def cancel(run_id: str, body: VersionInput, account=Depends(user)):
        return store.public(store.cancel(run_id, account['id'], body.version))

    @router.post('/runs/{run_id}/retry')
    def retry(run_id: str, body: VersionInput, account=Depends(user)):
        return store.public(store.retry(run_id, account['id'], body.version))

    @router.post('/runs/{run_id}/confirm')
    def confirm(run_id: str, body: ConfirmInput, account=Depends(user)):
        return store.public(store.confirm(run_id, account['id'], body))

    app.include_router(router)
