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
    from .ophthalmology.phenotypes import PHENOTYPE_CATALOG
    from .services import ProviderError
except ImportError:
    from ophthalmology.phenotypes import PHENOTYPE_CATALOG
    from services import ProviderError

# Catalog is maintained in server/ophthalmology/phenotypes.py.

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
                'source': entry['source'],
                'source_url': entry['source_url'],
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
