"""Bilingual ophthalmic phenotype terms mapped to current HPO identifiers.

English labels and identifiers follow the Human Phenotype Ontology (HPO).
Chinese labels and search aliases are editorial translations for retrieval and
documentation; matching a phrase never means that a condition is diagnosed.
"""
from __future__ import annotations

import re

SOURCE_URL = 'https://hpo.jax.org/'

# (HPO id, official English label, Chinese display label, subspecialty)
PHENOTYPE_ROWS: tuple[tuple[str, str, str, str], ...] = (
    # Ocular surface, cornea and lacrimal system
    ('HP:0000491', 'Keratitis', '角膜炎', '眼表与角膜'),
    ('HP:0000495', 'Recurrent corneal erosions', '复发性角膜上皮糜烂', '眼表与角膜'),
    ('HP:0000584', 'Punctate corneal epithelial erosions', '点状角膜上皮糜烂', '眼表与角膜'),
    ('HP:0001096', 'Keratoconjunctivitis', '角结膜炎', '眼表与角膜'),
    ('HP:0001131', 'Corneal dystrophy', '角膜营养不良', '眼表与角膜'),
    ('HP:0001149', 'Lattice corneal dystrophy', '格子状角膜营养不良', '眼表与角膜'),
    ('HP:0007802', 'Granular corneal dystrophy', '颗粒状角膜营养不良', '眼表与角膜'),
    ('HP:0007957', 'Corneal opacity', '角膜混浊', '眼表与角膜'),
    ('HP:0007727', 'Opacification of the corneal epithelium', '角膜上皮混浊', '眼表与角膜'),
    ('HP:0011486', 'Abnormal corneal thickness', '角膜厚度异常', '眼表与角膜'),
    ('HP:0011496', 'Corneal neovascularization', '角膜新生血管', '眼表与角膜'),
    ('HP:0012804', 'Corneal ulceration', '角膜溃疡', '眼表与角膜'),
    ('HP:0025341', 'Corneal keratic precipitates', '角膜后沉着物', '眼表与角膜'),
    ('HP:0025337', 'Red eye', '眼红', '眼表与角膜'),
    ('HP:0030953', 'Conjunctival hyperemia', '结膜充血', '眼表与角膜'),
    ('HP:0009926', 'Epiphora', '溢泪', '眼表与角膜'),
    ('HP:0001097', 'Keratoconjunctivitis sicca', '干眼表现', '眼表与角膜'),
    ('HP:0000613', 'Photophobia', '畏光', '眼表与角膜'),
    ('HP:0034804', 'Corneal foreign body sensation', '角膜异物感', '眼表与角膜'),
    ('HP:6000420', 'Burning eye sensation', '眼部灼热感', '眼表与角膜'),
    ('HP:0000509', 'Conjunctivitis', '结膜炎', '眼表与角膜'),
    ('HP:0007879', 'Allergic conjunctivitis', '过敏性结膜炎', '眼表与角膜'),
    ('HP:0031731', 'Increased tear production', '泪液分泌增多', '眼表与角膜'),
    ('HP:0000633', 'Decreased lacrimation', '泪液分泌减少', '眼表与角膜'),
    ('HP:0008000', 'Decreased corneal reflex', '角膜反射减弱', '眼表与角膜'),
    ('HP:0012155', 'Decreased corneal sensation', '角膜知觉减退', '眼表与角膜'),
    ('HP:0000585', 'Band keratopathy', '带状角膜变性', '眼表与角膜'),
    ('HP:0000563', 'Keratoconus', '圆锥角膜', '眼表与角膜'),
    ('HP:0000647', 'Sclerocornea', '角膜巩膜化', '眼表与角膜'),
    ('HP:0100583', 'Corneal perforation', '角膜穿孔', '眼表与角膜'),

    # Glaucoma and intraocular pressure
    ('HP:0000501', 'Glaucoma', '青光眼', '青光眼与眼压'),
    ('HP:0007906', 'Ocular hypertension', '高眼压', '青光眼与眼压'),
    ('HP:0012108', 'Open angle glaucoma', '开角型青光眼', '青光眼与眼压'),
    ('HP:0012109', 'Angle closure glaucoma', '闭角型青光眼', '青光眼与眼压'),
    ('HP:0007854', 'Glaucomatous visual field defect', '青光眼性视野缺损', '青光眼与眼压'),
    ('HP:0012632', 'Abnormal intraocular pressure', '眼压异常', '青光眼与眼压'),
    ('HP:0012633', 'Asymmetry of intraocular pressure', '双眼眼压不对称', '青光眼与眼压'),
    ('HP:0000594', 'Shallow anterior chamber', '前房浅', '青光眼与眼压'),
    ('HP:0001087', 'Developmental glaucoma', '发育性青光眼', '青光眼与眼压'),
    ('HP:0008007', 'Primary congenital glaucoma', '原发性先天性青光眼', '青光眼与眼压'),
    ('HP:0008041', 'Late onset congenital glaucoma', '迟发型先天性青光眼', '青光眼与眼压'),
    ('HP:0031973', 'Increased vertical cup-to-disc ratio', '垂直杯盘比增大', '青光眼与眼压'),
    ('HP:0012631', 'Pigment deposition in the trabecular meshwork', '小梁网色素沉积', '青光眼与眼压'),
    ('HP:0012627', 'Pseudoexfoliation', '假性剥脱', '青光眼与眼压'),
    ('HP:0032547', 'Low intraocular pressure', '低眼压', '青光眼与眼压'),

    # Lens and cataract
    ('HP:0000518', 'Cataract', '白内障', '晶状体与白内障'),
    ('HP:0011141', 'Age-related cataract', '年龄相关性白内障', '晶状体与白内障'),
    ('HP:0011142', 'Age-related nuclear cataract', '年龄相关性核性白内障', '晶状体与白内障'),
    ('HP:0011143', 'Age-related cortical cataract', '年龄相关性皮质性白内障', '晶状体与白内障'),
    ('HP:0011144', 'Age-related posterior subcapsular cataract', '年龄相关性后囊下白内障', '晶状体与白内障'),
    ('HP:0000523', 'Subcapsular cataract', '囊下白内障', '晶状体与白内障'),
    ('HP:0001115', 'Posterior polar cataract', '后极性白内障', '晶状体与白内障'),
    ('HP:0001132', 'Lens subluxation', '晶状体半脱位', '晶状体与白内障'),
    ('HP:0012019', 'Lens luxation', '晶状体脱位', '晶状体与白内障'),
    ('HP:0012629', 'Phakodonesis', '晶状体震颤', '晶状体与白内障'),
    ('HP:0100018', 'Nuclear cataract', '核性白内障', '晶状体与白内障'),
    ('HP:0100019', 'Cortical cataract', '皮质性白内障', '晶状体与白内障'),
    ('HP:0000517', 'Abnormal lens morphology', '晶状体形态异常', '晶状体与白内障'),
    ('HP:0001083', 'Ectopia lentis', '晶状体异位', '晶状体与白内障'),

    # Uveitis and ocular inflammation
    ('HP:0000554', 'Uveitis', '葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0012121', 'Panuveitis', '全葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0012122', 'Anterior uveitis', '前葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0012123', 'Posterior uveitis', '后葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0012124', 'Intermediate uveitis', '中间葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0001101', 'Iritis', '虹膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0001094', 'Iridocyclitis', '虹膜睫状体炎', '葡萄膜炎与眼内炎症'),
    ('HP:0007813', 'Nongranulomatous uveitis', '非肉芽肿性葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:5210345', 'Granulomatous uveitis', '肉芽肿性葡萄膜炎', '葡萄膜炎与眼内炎症'),
    ('HP:0011531', 'Vitritis', '玻璃体炎', '葡萄膜炎与眼内炎症'),
    ('HP:0031615', 'Hypopyon', '前房积脓', '葡萄膜炎与眼内炎症'),
    ('HP:0031616', 'Anterior chamber flare', '前房闪辉', '葡萄膜炎与眼内炎症'),
    ('HP:0025188', 'Retinal vasculitis', '视网膜血管炎', '葡萄膜炎与眼内炎症'),
    ('HP:0012424', 'Chorioretinitis', '脉络膜视网膜炎', '葡萄膜炎与眼内炎症'),

    # Retina, macula and vitreous
    ('HP:0000541', 'Retinal detachment', '视网膜脱离', '视网膜、黄斑与玻璃体'),
    ('HP:0012230', 'Rhegmatogenous retinal detachment', '孔源性视网膜脱离', '视网膜、黄斑与玻璃体'),
    ('HP:0012231', 'Serous retinal detachment', '浆液性视网膜脱离', '视网膜、黄斑与玻璃体'),
    ('HP:0000573', 'Retinal hemorrhage', '视网膜出血', '视网膜、黄斑与玻璃体'),
    ('HP:0007902', 'Vitreous hemorrhage', '玻璃体积血', '视网膜、黄斑与玻璃体'),
    ('HP:0012636', 'Retinal venous occlusion', '视网膜静脉阻塞', '视网膜、黄斑与玻璃体'),
    ('HP:0020161', 'Branch retinal artery occlusion', '视网膜分支动脉阻塞', '视网膜、黄斑与玻璃体'),
    ('HP:0020166', 'Central retinal vein occlusion', '视网膜中央静脉阻塞', '视网膜、黄斑与玻璃体'),
    ('HP:0011505', 'Cystoid macular edema', '囊样黄斑水肿', '视网膜、黄斑与玻璃体'),
    ('HP:0040049', 'Macular edema', '黄斑水肿', '视网膜、黄斑与玻璃体'),
    ('HP:0011508', 'Macular hole', '黄斑裂孔', '视网膜、黄斑与玻璃体'),
    ('HP:0100014', 'Epiretinal membrane', '视网膜前膜', '视网膜、黄斑与玻璃体'),
    ('HP:0011510', 'Drusen', '玻璃膜疣', '视网膜、黄斑与玻璃体'),
    ('HP:0025010', 'Foveal atrophy', '中心凹萎缩', '视网膜、黄斑与玻璃体'),
    ('HP:0000608', 'Macular degeneration', '黄斑变性', '视网膜、黄斑与玻璃体'),
    ('HP:0012508', 'Metamorphopsia', '视物变形', '视网膜、黄斑与玻璃体'),
    ('HP:0100832', 'Vitreous floaters', '飞蚊症', '视网膜、黄斑与玻璃体'),
    ('HP:0030786', 'Photopsia', '闪光感', '视网膜、黄斑与玻璃体'),
    ('HP:0001123', 'Visual field defect', '视野缺损', '视网膜、黄斑与玻璃体'),
    ('HP:0000575', 'Scotoma', '暗点', '视网膜、黄斑与玻璃体'),
    ('HP:0001095', 'Hypertensive retinopathy', '高血压性视网膜病变', '视网膜、黄斑与玻璃体'),
    ('HP:0025567', 'Central serous chorioretinopathy', '中心性浆液性脉络膜视网膜病变', '视网膜、黄斑与玻璃体'),
    ('HP:0000580', 'Pigmentary retinopathy', '色素性视网膜病变', '视网膜、黄斑与玻璃体'),
    ('HP:0000510', 'Rod-cone dystrophy', '杆锥细胞营养不良', '视网膜、黄斑与玻璃体'),
    ('HP:0000662', 'Nyctalopia', '夜盲', '视网膜、黄斑与玻璃体'),
    ('HP:0011506', 'Choroidal neovascularization', '脉络膜新生血管', '视网膜、黄斑与玻璃体'),
    ('HP:0011532', 'Subretinal exudate', '视网膜下渗出物', '视网膜、黄斑与玻璃体'),

    # Optic nerve and visual pathway
    ('HP:0100653', 'Optic neuritis', '视神经炎', '视神经与视路'),
    ('HP:0000648', 'Optic atrophy', '视神经萎缩', '视神经与视路'),
    ('HP:0001138', 'Optic neuropathy', '视神经病变', '视神经与视路'),
    ('HP:0001085', 'Papilledema', '视乳头水肿', '视神经与视路'),
    ('HP:0000543', 'Optic disc pallor', '视盘苍白', '视神经与视路'),
    ('HP:0000609', 'Optic nerve hypoplasia', '视神经发育不全', '视神经与视路'),
    ('HP:0000587', 'Abnormal optic nerve morphology', '视神经形态异常', '视神经与视路'),
    ('HP:0012426', 'Optic disc drusen', '视盘玻璃膜疣', '视神经与视路'),
    ('HP:0000538', 'Pseudopapilledema', '假性视乳头水肿', '视神经与视路'),
    ('HP:0007922', 'Hypermyelinated retinal nerve fibers', '视网膜神经纤维髓鞘化', '视神经与视路'),
    ('HP:0020119', 'Abnormal retinal nerve fiber layer morphology', '视网膜神经纤维层形态异常', '视神经与视路'),
    ('HP:0007807', 'Optic nerve compression', '视神经受压', '视神经与视路'),
    ('HP:0000551', 'Color vision defect', '色觉异常', '视神经与视路'),

    # Refraction and visual function
    ('HP:0000545', 'Myopia', '近视', '屈光与视觉功能'),
    ('HP:0011003', 'High myopia', '高度近视', '屈光与视觉功能'),
    ('HP:0000540', 'Hypermetropia', '远视', '屈光与视觉功能'),
    ('HP:0000483', 'Astigmatism', '散光', '屈光与视觉功能'),
    ('HP:0000622', 'Blurred vision', '视物模糊', '屈光与视觉功能'),
    ('HP:0007663', 'Reduced visual acuity', '视力下降', '屈光与视觉功能'),
    ('HP:0001141', 'Severely reduced visual acuity', '视力严重下降', '屈光与视觉功能'),
    ('HP:0001117', 'Sudden loss of visual acuity', '视力突然下降', '屈光与视觉功能'),
    ('HP:0000572', 'Visual loss', '视力丧失', '屈光与视觉功能'),
    ('HP:0000618', 'Blindness', '失明', '屈光与视觉功能'),
    ('HP:0000651', 'Diplopia', '复视', '屈光与视觉功能'),
    ('HP:0000639', 'Nystagmus', '眼球震颤', '屈光与视觉功能'),
    ('HP:0000486', 'Strabismus', '斜视', '屈光与视觉功能'),
    ('HP:0000646', 'Amblyopia', '弱视', '屈光与视觉功能'),
    ('HP:0031590', 'Asthenopia', '视疲劳', '屈光与视觉功能'),
    ('HP:0011514', 'Abnormality of binocular vision', '双眼视觉异常', '屈光与视觉功能'),
    ('HP:0032036', 'Reduced contrast sensitivity', '对比敏感度降低', '屈光与视觉功能'),
    ('HP:0000657', 'Oculomotor apraxia', '眼动失用', '屈光与视觉功能'),

    # Ocular trauma and urgent findings
    ('HP:0010727', 'Spontaneous rupture of the globe', '眼球破裂', '眼外伤与急症体征'),
    ('HP:0011886', 'Hyphema', '前房积血', '眼外伤与急症体征'),
    ('HP:0011885', 'Hemorrhage of the eye', '眼内出血', '眼外伤与急症体征'),
    ('HP:0011896', 'Subconjunctival hemorrhage', '结膜下出血', '眼外伤与急症体征'),
    ('HP:0011958', 'Retinal perforation', '视网膜穿孔', '眼外伤与急症体征'),
    ('HP:0000667', 'Phthisis bulbi', '眼球萎缩', '眼外伤与急症体征'),
    ('HP:0000520', 'Proptosis', '眼球突出', '眼外伤与急症体征'),
    ('HP:0034252', 'Absent corneal reflex', '角膜反射消失', '眼外伤与急症体征'),
    ('HP:0025337', 'Red eye', '眼红', '眼外伤与急症体征'),
)

CATEGORY_CHECK_POINTS = {
    '眼表与角膜': '记录单眼或双眼侧别、起病时间、疼痛和视力变化，并注明裂隙灯与角膜检查来源。',
    '青光眼与眼压': '记录左右眼眼压数值、测量时间与方法，并核对房角、视盘和视野等已有检查资料。',
    '晶状体与白内障': '记录左右眼视力、晶状体检查及对日常视觉功能的影响，避免将表型标签写成确诊。',
    '葡萄膜炎与眼内炎症': '记录起病时间、侧别、前房和玻璃体所见，以及既往眼病和全身病史。',
    '视网膜、黄斑与玻璃体': '记录侧别、起病速度、视力与视野表现，并关联眼底、OCT 或其他已完成检查。',
    '视神经与视路': '记录视力、瞳孔、色觉、视野和视盘检查的原始结果及检查日期。',
    '屈光与视觉功能': '注明裸眼或矫正状态、检查距离、侧别及具体视力/屈光数值。',
    '眼外伤与急症体征': '记录受伤时间、致伤方式、侧别和已完成检查；突发严重症状需由专业人员及时评估。',
}

_COMMON_ALIASES = {
    'HP:0007663': ('视力减退', '看不清', '看东西模糊', '视力模糊'),
    'HP:0000622': ('看不清', '看东西模糊', '模糊视物'),
    'HP:0012508': ('直线变弯', '视物扭曲', '看直线弯曲'),
    'HP:0100832': ('飞蚊', '眼前黑影', '黑点飘动'),
    'HP:0030786': ('眼前闪光', '闪电感', '打闪'),
    'HP:0007906': ('眼压升高', '眼压高', '高眼压'),
    'HP:0000575': ('中心暗点', '视野暗点', '固定暗点'),
    'HP:0001123': ('视野遮挡', '幕状遮挡', '视野缩窄'),
    'HP:0009926': ('流泪', '迎风流泪', '眼泪多'),
    'HP:0001097': ('干眼', '眼干', '眼睛干涩', '干涩'),
    'HP:0200026': ('眼痛', '眼胀痛', '眼球痛'),
    'HP:0025337': ('眼睛发红', '结膜充血'),
    'HP:0000651': ('重影', '看东西重影', '双影'),
    'HP:0000483': ('散光', '屈光散光'),
    'HP:0011003': ('高度近视', '病理性近视'),
}

PHENOTYPE_CATALOG: list[dict] = []
_seen_ids: set[str] = set()
for _hpo_id, _english, _label, _category in PHENOTYPE_ROWS:
    if _hpo_id in _seen_ids:
        continue
    _seen_ids.add(_hpo_id)
    _parts = [part.strip() for part in re.split(r'[/、，,（）()]+', _label) if len(part.strip()) >= 2]
    _synonyms = list(dict.fromkeys([_label, *_parts, _english, *_COMMON_ALIASES.get(_hpo_id, ())]))
    PHENOTYPE_CATALOG.append({
        'hpo_id': _hpo_id,
        'label': _label,
        'english_name': _english,
        'category': _category,
        'synonyms': _synonyms,
        'check_points': CATEGORY_CHECK_POINTS[_category],
        'source': 'Human Phenotype Ontology (HPO)',
        'source_url': SOURCE_URL,
    })
