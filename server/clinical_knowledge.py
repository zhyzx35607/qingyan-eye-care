"""Deterministic HPO-style ophthalmic phenotype standardization & BM25 reference retrieval.

All phenotype mappings and literature summaries come from curated public clinical knowledge.
No fabricated DOIs or unverified diagnostic claims are produced.
"""
from __future__ import annotations

import json
import math
import re
from collections import Counter
from pathlib import Path

try:
    from .services import ProviderError
except ImportError:
    from services import ProviderError

PHENOTYPE_CATALOG: list[dict] = [
    {
        'hpo_id': 'HP:0007663',
        'label': '视力下降 / 视物模糊',
        'english_name': 'Reduced visual acuity / Blurred vision',
        'category': '视觉功能',
        'synonyms': ['视物模糊', '视力下降', '看不清', '看东西模糊', '视力减退', '视力模糊', 'blurred vision'],
        'check_points': '需核实单眼或双眼起病、突发还是渐进、远视力/近视力变化及矫正视力数值。',
    },
    {
        'hpo_id': 'HP:0012508',
        'label': '视物变形',
        'english_name': 'Metamorphopsia',
        'category': '黄斑症状',
        'synonyms': ['视物变形', '直线变弯', '看直线弯曲', '视物扭曲', '变形', 'metamorphopsia'],
        'check_points': '提示关注黄斑区病变可能，建议核实黄斑 OCT 与 Amsler 方格表检查记录。',
    },
    {
        'hpo_id': 'HP:0100832',
        'label': '玻璃体混浊 / 飞蚊症',
        'english_name': 'Vitreous floaters',
        'category': '玻璃体视网膜',
        'synonyms': ['飞蚊症', '飞蚊', '眼前黑影', '黑影飘动', '黑点飘动', '蚊子飞', 'floaters'],
        'check_points': '需核实黑影数量是否短期骤增、是否伴闪光感或固定幕状遮挡，排查视网膜裂孔风险。',
    },
    {
        'hpo_id': 'HP:0030593',
        'label': '闪光感',
        'english_name': 'Photopsia',
        'category': '玻璃体视网膜',
        'synonyms': ['闪光感', '眼前闪光', '闪电感', '打闪', 'photopsia'],
        'check_points': '玻璃体视网膜牵拉常见信号，合并飞蚊骤增或视野遮挡时需提示尽快散瞳查周边眼底。',
    },
    {
        'hpo_id': 'HP:0007906',
        'label': '高眼压 / 眼压升高',
        'english_name': 'Ocular hypertension',
        'category': '眼压与青光眼',
        'synonyms': ['眼压升高', '高眼压', '眼压高', '眼压偏高', 'ocular hypertension'],
        'check_points': '需记录双侧眼压具体数值（mmHg）、测量方式、中央角膜厚度及视盘杯盘比/视野记录。',
    },
    {
        'hpo_id': 'HP:0000579',
        'label': '中心暗点 / 视野暗点',
        'english_name': 'Scotoma',
        'category': '视野与视神经',
        'synonyms': ['中心暗点', '暗点', '黑影固定遮挡', '视野黑团', '中间黑影', 'scotoma'],
        'check_points': '需区分固定暗点与飘动黑影，核实黄斑 OCT、视神经检查与自动视野计结果。',
    },
    {
        'hpo_id': 'HP:0001123',
        'label': '视野缺损 / 幕状遮挡',
        'english_name': 'Visual field defect',
        'category': '视野与视神经',
        'synonyms': ['视野缺损', '视野遮挡', '幕状遮挡', '余光看不见', '视野缩窄', 'visual field defect'],
        'check_points': '突发幕状遮挡需警惕视网膜脱离或血管阻塞；渐进性视野缩窄需关注青光眼或视路病变。',
    },
    {
        'hpo_id': 'HP:0000613',
        'label': '畏光',
        'english_name': 'Photophobia',
        'category': '眼表与前节',
        'synonyms': ['畏光', '怕光', '见光流泪', '强光刺眼', '眩光', 'photophobia'],
        'check_points': '需结合流泪、眼红、角膜上皮情况或晶状体混浊情况综合记录。',
    },
    {
        'hpo_id': 'HP:0009926',
        'label': '流泪增多 / 溢泪',
        'english_name': 'Epiphora / Excessive lacrimation',
        'category': '眼表与泪器',
        'synonyms': ['流泪', '溢泪', '迎风流泪', '眼泪多', '流眼泪', 'epiphora'],
        'check_points': '需区分眼表刺激所致反射性流泪与泪道狭窄/阻塞所致溢泪。',
    },
    {
        'hpo_id': 'HP:0001097',
        'label': '眼干涩 / 干眼表现',
        'english_name': 'Keratoconjunctivitis sicca / Dry eye',
        'category': '眼表与前节',
        'synonyms': ['眼干', '干涩', '眼睛干涩', '双眼干涩', '异物感', '磨砂感', '灼热感', 'dry eye'],
        'check_points': '建议记录每日屏幕用眼时长、人工泪液使用史、泪膜破裂时间（BUT）及睑板腺情况。',
    },
    {
        'hpo_id': 'HP:0200026',
        'label': '眼痛 / 眼胀痛',
        'english_name': 'Ocular pain',
        'category': '疼痛与急症信号',
        'synonyms': ['眼痛', '眼胀', '眼胀痛', '眼球痛', '刺痛', '胀痛', 'ocular pain'],
        'check_points': '剧烈眼胀痛伴同侧头痛、恶心呕吐或虹视时，须高度警惕急性闭角型青光眼发作。',
    },
    {
        'hpo_id': 'HP:0025337',
        'label': '结膜充血 / 眼红',
        'english_name': 'Conjunctival hyperemia / Red eye',
        'category': '眼表与前节',
        'synonyms': ['眼红', '眼睛发红', '充血', '结膜充血', '血丝多', 'red eye'],
        'check_points': '需记录分泌物性状（水样/黏脓性）、是否伴疼痛及视力下降、隐形眼镜配戴史。',
    },
    {
        'hpo_id': 'HP:0000651',
        'label': '复视 / 重影',
        'english_name': 'Diplopia',
        'category': '眼肌与屈光',
        'synonyms': ['复视', '重影', '看东西重影', '双影', 'diplopia'],
        'check_points': '关键鉴别为遮盖一眼后重影是否消失（单眼复视多见于屈光/晶状体问题，双眼复视需查眼外肌与神经）。',
    },
    {
        'hpo_id': 'HP:0012798',
        'label': '虹视',
        'english_name': 'Halos around lights',
        'category': '眼压与角膜水肿',
        'synonyms': ['虹视', '看灯有彩虹圈', '光圈', '彩色光环'],
        'check_points': '常见于角膜水肿或眼压急剧升高，建议核实眼压与角膜透明度。',
    },
]

_NEGATION_PATTERN = re.compile(r'(?:无|未见|否认|没有|不伴|未出现)[^，。；,\n]{0,8}$')

MEDICAL_KEYWORD_PATTERNS: list[tuple[str, str]] = [
    ('视物模糊', 'symptom'),
    ('视力下降', 'symptom'),
    ('视物变形', 'symptom'),
    ('飞蚊症', 'symptom'),
    ('闪光感', 'symptom'),
    ('视野缺损', 'symptom'),
    ('幕状遮挡', 'red_flag'),
    ('中心暗点', 'symptom'),
    ('畏光', 'symptom'),
    ('流泪', 'symptom'),
    ('干涩', 'symptom'),
    ('异物感', 'symptom'),
    ('眼胀痛', 'red_flag'),
    ('眼痛', 'symptom'),
    ('虹视', 'red_flag'),
    ('眼红', 'symptom'),
    ('复视', 'symptom'),
    ('重影', 'symptom'),
    ('眼压升高', 'sign'),
    ('眼压', 'exam'),
    ('视力', 'exam'),
    ('屈光', 'exam'),
    ('裂隙灯', 'exam'),
    ('眼底', 'exam'),
    ('OCT', 'exam'),
    ('黄斑', 'anatomy'),
    ('视网膜', 'anatomy'),
    ('晶状体', 'anatomy'),
    ('视神经', 'anatomy'),
    ('角膜', 'anatomy'),
    ('糖尿病', 'history'),
    ('高血压', 'history'),
    ('高度近视', 'history'),
    ('白内障', 'disease'),
    ('青光眼', 'disease'),
    ('干眼', 'disease'),
    ('黄斑水肿', 'disease'),
    ('黄斑变性', 'disease'),
    ('过敏', 'allergy'),
    ('青霉素', 'allergy'),
    ('磺胺', 'allergy'),
    ('阿托品', 'medication'),
    ('散瞳', 'exam'),
    ('人工泪液', 'medication'),
    ('玻璃体腔注药', 'treatment'),
]


def extract_phenotypes(text: str) -> list[dict]:
    """Extract positive ophthalmic phenotypes and map to curated HPO terms."""
    cleaned = (text or '').strip()
    if not cleaned:
        return []
    lowered = cleaned.lower()
    matched: list[dict] = []
    for entry in PHENOTYPE_CATALOG:
        found_term = None
        negated = False
        for syn in entry['synonyms']:
            syn_lower = syn.lower()
            idx = lowered.find(syn_lower)
            if idx == -1:
                continue
            prefix = cleaned[max(0, idx - 10):idx]
            if _NEGATION_PATTERN.search(prefix):
                negated = True
                continue
            found_term = syn
            break
        if not found_term:
            # Also detect numeric IOP > 21 mmHg as HP:0007906
            if entry['hpo_id'] == 'HP:0007906':
                for m in re.finditer(r'眼压[^\d\n]{0,8}(\d{2})(?:\.\d+)?\s*(?:mmhg)?', lowered):
                    if float(m.group(1)) > 21:
                        found_term = m.group(0)
                        break
        if found_term and not negated:
            matched.append({
                'hpo_id': entry['hpo_id'],
                'label': entry['label'],
                'english_name': entry['english_name'],
                'category': entry['category'],
                'matched_term': found_term,
                'check_points': entry['check_points'],
            })
    return matched


def extract_medical_keywords(text: str) -> list[dict]:
    """Extract highlighted medical keywords with categories for voice transcripts."""
    cleaned = (text or '').strip()
    if not cleaned:
        return []
    seen: set[str] = set()
    results: list[dict] = []
    for term, category in MEDICAL_KEYWORD_PATTERNS:
        if term.lower() in cleaned.lower() and term not in seen:
            seen.add(term)
            results.append({'term': term, 'category': category})
    for pheno in extract_phenotypes(cleaned):
        if pheno['matched_term'] not in seen:
            seen.add(pheno['matched_term'])
            results.append({
                'term': pheno['matched_term'],
                'category': 'phenotype',
                'hpo_id': pheno['hpo_id'],
                'standard_label': pheno['label'],
            })
    return results[:18]


def _tokenize(text: str) -> list[str]:
    lowered = (text or '').lower()
    en_tokens = re.findall(r'hp:\d{7}|[a-z0-9]{2,}', lowered)
    zh_chunks = re.findall(r'[\u4e00-\u9fff]{2,}', lowered)
    bigrams: list[str] = []
    for chunk in zh_chunks:
        if len(chunk) == 2:
            bigrams.append(chunk)
        else:
            bigrams.extend(chunk[i:i + 2] for i in range(len(chunk) - 1))
    return en_tokens + bigrams


def search_curated_references(knowledge_path: Path, query: str, limit: int = 4) -> dict:
    """BM25 + curated keyword fusion search over local verified clinical guidelines."""
    if not knowledge_path.is_file():
        return {'query': query, 'phenotypes': [], 'items': [], 'summary': '本地循证资料库文件不存在。'}
    raw = json.loads(knowledge_path.read_text(encoding='utf-8'))
    items = raw.get('items', []) if isinstance(raw, dict) else raw
    if not isinstance(items, list):
        raise ProviderError('本地资料库格式无效。')

    phenotypes = extract_phenotypes(query)
    augmented_query = query + ' ' + ' '.join(f"{p['hpo_id']} {p['label']}" for p in phenotypes)
    q_lower = augmented_query.lower()
    q_tokens = _tokenize(augmented_query)
    if not q_tokens and not q_lower.strip():
        return {'query': query, 'phenotypes': phenotypes, 'items': [], 'summary': '请输入检索词或症状描述。'}

    docs: list[tuple[dict, list[str], str]] = []
    df: Counter[str] = Counter()
    for item in items:
        if not isinstance(item, dict) or not item.get('id') or not item.get('title'):
            continue
        content = str(item.get('content', item.get('detail', item.get('text', ''))))
        if not content:
            continue
        doc_text = f"{item['title']} {' '.join(str(k) for k in item.get('keywords', []))} {content}"
        tokens = _tokenize(doc_text)
        docs.append((item, tokens, content))
        for tok in set(tokens):
            df[tok] += 1

    total_docs = max(len(docs), 1)
    avg_dl = sum(len(tokens) for _, tokens, _ in docs) / total_docs if docs else 1.0
    k1, b = 1.5, 0.75
    grade_bonus = {'高': 1.2, '指南共识': 1.15, '中': 0.9, '规范说明': 0.8, '低': 0.6}

    scored: list[tuple[float, dict]] = []
    for item, tokens, content in docs:
        tf = Counter(tokens)
        dl = max(len(tokens), 1)
        bm25 = 0.0
        for tok in q_tokens:
            if tf[tok] == 0:
                continue
            idf = math.log(1.0 + (total_docs - df[tok] + 0.5) / (df[tok] + 0.5))
            denom = tf[tok] + k1 * (1.0 - b + b * dl / avg_dl)
            bm25 += idf * (tf[tok] * (k1 + 1.0)) / denom
        keys = [str(k).lower() for k in item.get('keywords', [])]
        kw_hits = [k for k in keys if k and k in q_lower]
        score = bm25 + 3.2 * len(kw_hits)
        if score <= 0.35 and not kw_hits:
            continue
        grade = str(item.get('evidence_grade', '规范说明'))
        score *= grade_bonus.get(grade, 0.85)
        entry = {
            'id': str(item['id']),
            'title': str(item['title']),
            'kind': 'reference',
            'study_type': str(item.get('study_type', '参考资料')),
            'evidence_grade': grade,
            'year': int(item['year']) if isinstance(item.get('year'), int) else 2026,
            'journal': str(item.get('journal', item.get('source', '清眼本地资料卡'))),
            'source': str(item.get('source', '清眼本地资料卡')),
            'matched_keywords': kw_hits[:6],
            'score': round(score, 2),
            'detail': content[:1600],
        }
        url = item.get('url')
        if isinstance(url, str) and url.startswith(('https://', 'http://')):
            entry['url'] = url
        scored.append((score, entry))

    ranked = [entry for _, entry in sorted(scored, key=lambda pair: (-pair[0], pair[1]['id']))[: max(1, min(limit, 8))]]
    if not ranked:
        summary = '本地循证资料库未检索到高相关条目；请补充具体眼科症状、体征或检查名称后再试。'
    else:
        top_titles = '；'.join(f"《{r['title']}》（{r['evidence_grade']}）" for r in ranked[:3])
        pheno_note = (
            '识别表型：' + '、'.join(f"{p['label']}({p['hpo_id']})" for p in phenotypes[:4]) + '。'
            if phenotypes else ''
        )
        summary = (
            f"{pheno_note}本地循证检索命中 {len(ranked)} 条精选指南/资料卡：{top_titles}。"
            f"核心核对建议：{ranked[0]['detail'][:140]}（仅作资料整理与循证核对参考，不替代医师面诊）。"
        )
    return {
        'query': query,
        'phenotypes': phenotypes,
        'items': ranked,
        'summary': summary,
    }


def generate_follow_up_suggestions(user_text: str, assistant_text: str = '', has_images: bool = False) -> list[str]:
    """Generate 1-3 dynamic guided follow-up chips tailored to current ophthalmic inquiry."""
    combined = f'{user_text}\n{assistant_text}'
    phenotypes = extract_phenotypes(user_text)
    hpo_ids = {p['hpo_id'] for p in phenotypes}
    suggestions: list[str] = []

    if {'HP:0100832', 'HP:0030593', 'HP:0001123'} & hpo_ids:
        suggestions.append('黑影或闪光感是近期突然增多的吗？有无固定幕状视野遮挡？')
        suggestions.append('既往是否有高度近视、眼底激光史或近期眼部外伤？')
    elif {'HP:0012508', 'HP:0000579'} & hpo_ids:
        suggestions.append('单眼遮盖交替看直线（如门框/方格）时，哪只眼视物变形更明显？')
        suggestions.append('是否做过黄斑 OCT 或眼底照相？有无糖尿病、高血压或吸烟史？')
    elif {'HP:0007906', 'HP:0200026', 'HP:0012798'} & hpo_ids:
        suggestions.append('眼胀痛发作时是否伴同侧头痛、恶心或看灯光有彩色光圈？')
        suggestions.append('近期测过左右眼眼压数值吗？直系亲属有无青光眼病史？')
    elif {'HP:0001097', 'HP:0000613', 'HP:0009926'} & hpo_ids:
        suggestions.append('每天连续看屏幕大约几小时？症状在午后或空调环境下会加重吗？')
        suggestions.append('目前是否配戴隐形眼镜或正在使用人工泪液/其他滴眼液？')

    if not re.search(r'左眼|右眼|双眼|单眼', user_text):
        suggestions.append('补充说明：症状发生在左眼、右眼还是双眼，持续了多久？')
    if not has_images and len(suggestions) < 3:
        suggestions.append('需要提前准备哪些眼科检查记录（视力、眼压、眼底或 OCT）？')
    if len(suggestions) < 3 and not re.search(r'过敏|糖尿病|高血压|手术', combined):
        suggestions.append('既往有无眼部手术史、慢性病（糖尿病/高血压）或药物过敏史？')

    deduped: list[str] = []
    for item in suggestions:
        if item not in deduped:
            deduped.append(item)
        if len(deduped) == 3:
            break
    return deduped
