import 'package:flutter/material.dart';
import '../core/api.dart';
import 'auth_page.dart';
import 'chat_page.dart';
import 'diagnosis_page.dart';
import 'reports_page.dart';
import 'resources_page.dart';
import 'voice_page.dart';
import 'voice_summary_page.dart';
import 'model_settings_page.dart';
import 'records_page.dart';
import 'agent_page.dart';
import '../widgets/ophthalmic_trend.dart';

class AppShell extends StatefulWidget {
  final Api api;
  const AppShell({super.key, required this.api});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  int _visit = 0;
  static const _labels = ['工作台', '智能问诊', '辅助诊疗', '报告档案', '健康参考'];
  static const _icons = [
    Icons.dashboard_outlined,
    Icons.forum_outlined,
    Icons.medical_services_outlined,
    Icons.folder_open_outlined,
    Icons.favorite_border,
  ];
  void _navigate(int i) => setState(() {
    _index = i;
    _visit++;
  });
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final api = widget.api;
    final pages = [
      HomePage(
        key: ValueKey(_index == 0 ? _visit : -1),
        api: api,
        onNavigate: _navigate,
      ),
      ChatPage(api: api),
      DiagnosisPage(api: api),
      ReportsPage(key: ValueKey(_index == 3 ? _visit : -1), api: api),
      ResourcesPage(api: api),
    ];
    return Scaffold(
      appBar: wide
          ? null
          : AppBar(
              title: const Text(
                '清眼',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              actions: [
                IconButton(
                  tooltip: '个人与连接设置',
                  onPressed: () => _profile(context),
                  icon: const Icon(Icons.person_outline),
                ),
              ],
            ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _navigate,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              destinations: List.generate(
                5,
                (i) => NavigationDestination(
                  icon: Icon(_icons[i]),
                  label: _labels[i],
                ),
              ),
            ),
      body: SafeArea(
        child: Row(
          children: [
            if (wide)
              Container(
                width: 230,
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(20, 30, 20, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(left: 12),
                      child: Row(
                        children: [
                          Icon(
                            Icons.visibility_outlined,
                            color: Color(0xFF127B70),
                            size: 30,
                          ),
                          SizedBox(width: 10),
                          Text(
                            '清眼',
                            style: TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF174E45),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(left: 13, top: 8),
                      child: Text(
                        '智慧眼科辅助诊疗',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF7B928C),
                        ),
                      ),
                    ),
                    const SizedBox(height: 40),
                    const Padding(
                      padding: EdgeInsets.only(left: 14, bottom: 10),
                      child: Text(
                        '我的工作空间',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF8A9C97),
                        ),
                      ),
                    ),
                    ...List.generate(
                      5,
                      (i) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          selected: _index == i,
                          selectedTileColor: const Color(0xFFE5F2EC),
                          selectedColor: const Color(0xFF157462),
                          leading: Icon(_icons[i], size: 22),
                          title: Text(
                            _labels[i],
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: _index == i
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                          onTap: () => _navigate(i),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F7F4),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.visibility_outlined, color: Color(0xFF648B77)),
                          SizedBox(height: 8),
                          Text(
                            '清眼 · 开源版',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            '用完整的记录，\n支持每一次沟通。',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF7B928C),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: const Color(0xFFDCEDE5),
                        child: Text(
                          (api.user?['name'] ?? '清')
                              .toString()
                              .characters
                              .first,
                        ),
                      ),
                      title: Text(
                        api.user?['name'] ?? '个人用户',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        api.user?['role'] == 'doctor' ? '医生学习角色' : '个人用户',
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: const Icon(Icons.settings_outlined, size: 19),
                      onTap: () => _profile(context),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    Container(
                      height: 80,
                      padding: const EdgeInsets.symmetric(horizontal: 36),
                      child: Row(
                        children: [
                          Text(
                            _labels[_index],
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Icon(
                            Icons.circle,
                            size: 7,
                            color: api.health['status'] == 'offline'
                                ? Colors.orange
                                : const Color(0xFF3D9C7B),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            api.health['status'] == 'offline'
                                ? '服务未连接'
                                : api.health['mode'] == 'live'
                                ? 'AI 服务已接入'
                                : '本地演示环境',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF687F78),
                            ),
                          ),
                          const SizedBox(width: 20),
                          Text(
                            '${DateTime.now().year}.${DateTime.now().month.toString().padLeft(2, '0')}.${DateTime.now().day.toString().padLeft(2, '0')}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF889A94),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: IndexedStack(index: _index, children: pages),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _profile(BuildContext context) async {
    final api = widget.api;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                api.user?['name'] ?? '',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text('账户：${api.user?['username']}'),
              const SizedBox(height: 20),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'patient', label: Text('个人用户')),
                  ButtonSegment(value: 'doctor', label: Text('医生学习角色')),
                ],
                selected: {api.user?['role'] ?? 'patient'},
                onSelectionChanged: (v) async {
                  try {
                    await api.updateProfile({'role': v.first});
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                    }
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(
                        ctx,
                      ).showSnackBar(SnackBar(content: Text('$e')));
                    }
                  }
                },
              ),
              const SizedBox(height: 16),
              const Text(
                '角色用于调整学习工作流入口，不代表真实医生资质认证。',
                style: TextStyle(fontSize: 12, color: Color(0xFF7E918B)),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ModelSettingsPage(api: api),
                    ),
                  );
                },
                icon: const Icon(Icons.hub_outlined),
                label: const Text('模型服务接入'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  showServerSettings(context, api);
                },
                icon: const Icon(Icons.dns_outlined),
                label: const Text('服务连接与环境'),
              ),
              TextButton(
                onPressed: () async {
                  try {
                    await api.logout();
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                    }
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(
                        ctx,
                      ).showSnackBar(SnackBar(content: Text('$e')));
                    }
                  }
                },
                child: const Text('退出登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  final Api api;
  final ValueChanged<int> onNavigate;
  const HomePage({super.key, required this.api, required this.onNavigate});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<dynamic> _reports = [];
  List<Map<String, dynamic>> _timelinePatients = [];
  String _timelineNotice = '';
  int _conversations = 0, _cases = 0;
  bool _loading = true;
  String? _error;

  Future<void> _openRecords() async {
    final selection = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(builder: (_) => RecordsPage(api: widget.api)),
    );
    if (!mounted || selection == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('继续诊疗')),
          body: DiagnosisPage(
            api: widget.api,
            initialRecord: selection,
            protectRoute: true,
          ),
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.api.get('/reports'),
        widget.api.get('/conversations'),
        widget.api.get('/cases'),
        widget.api.get('/timeline'),
      ]);
      if (mounted) {
        final timelineData = results[3] is Map
            ? Map<String, dynamic>.from(results[3] as Map)
            : <String, dynamic>{};
        setState(() {
          _reports = results[0];
          _conversations = (results[1] as List).length;
          _cases = (results[2] as List).length;
          _timelinePatients = timelineData['patients'] is List
              ? (timelineData['patients'] as List)
                    .whereType<Map>()
                    .map((item) => Map<String, dynamic>.from(item))
                    .toList()
              : [];
          _timelineNotice = '${timelineData['notice'] ?? ''}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        MediaQuery.sizeOf(context).width > 800 ? 36 : 20,
        12,
        MediaQuery.sizeOf(context).width > 800 ? 36 : 20,
        30,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '你好，${widget.api.user?['name'] ?? '同学'}',
                      style: Theme.of(context).textTheme.headlineLarge,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '从一次沟通开始，让眼健康管理更有条理。',
                      style: TextStyle(color: Color(0xFF7A8D86)),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新工作台',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 26),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF174E45), Color(0xFF2C7563)],
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '一份资料，一条完整的诊疗路径',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '整理症状与病史，提交眼科影像，\n查看辅助分析并生成专属报告。',
                        style: TextStyle(color: Color(0xFFBFDDD1), height: 1.8),
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFD7ECAC),
                          foregroundColor: const Color(0xFF224837),
                        ),
                        onPressed: () => widget.onNavigate(
                          widget.api.user?['role'] == 'doctor' ? 2 : 1,
                        ),
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        label: Text(
                          widget.api.user?['role'] == 'doctor'
                              ? '开始辅助诊疗'
                              : '开始智能问诊',
                        ),
                      ),
                    ],
                  ),
                ),
                if (MediaQuery.sizeOf(context).width > 700)
                  const Padding(
                    padding: EdgeInsets.only(left: 32, right: 16),
                    child: Icon(
                      Icons.visibility_outlined,
                      size: 140,
                      color: Color(0xFF79B49C),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Card(
            child: ListTile(
              key: const ValueKey('open-agent-assistant'),
              contentPadding: const EdgeInsets.all(20),
              leading: const Icon(
                Icons.account_tree_outlined,
                color: Color(0xFF127B70),
                size: 30,
              ),
              title: const Text(
                'Agent 资料助手',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text('检查缺项、调用资料工具、生成病历草稿；每一步可回看，由你确认归档。'),
              trailing: const Icon(Icons.arrow_forward),
              onTap: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => AgentPage(api: widget.api)),
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (_error != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.wifi_off),
                title: Text(_error!),
                trailing: TextButton(onPressed: _load, child: const Text('重试')),
              ),
            ),
          if (_loading) const LinearProgressIndicator(),
          LayoutBuilder(
            builder: (ctx, c) => Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                _metric(
                  '问诊会话',
                  _conversations,
                  '每次交流都可以回看',
                  Icons.chat_bubble_outline,
                  1,
                  c.maxWidth,
                ),
                _metric(
                  '患者记录',
                  _cases,
                  '资料与影像统一管理',
                  Icons.assignment_ind_outlined,
                  2,
                  c.maxWidth,
                  action: _openRecords,
                ),
                _metric(
                  '诊疗报告',
                  _reports.length,
                  '查看、下载与整理报告',
                  Icons.description_outlined,
                  3,
                  c.maxWidth,
                ),
              ],
            ),
          ),
          if (_timelinePatients.isNotEmpty) ...[
            const SizedBox(height: 20),
            OphthalmicTrendCard(
              key: const ValueKey('home-trend-card'),
              patientName:
                  '${_timelinePatients.first['patient_name'] ?? '最近病例'}',
              visits: _timelinePatients.first['visits'] is List
                  ? (_timelinePatients.first['visits'] as List)
                        .whereType<Map>()
                        .map((item) => Map<String, dynamic>.from(item))
                        .toList()
                  : const [],
              notice: _timelineNotice,
            ),
          ],
          const SizedBox(height: 30),
          Row(
            children: [
              Text('常用服务', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(width: 12),
              const Text(
                '从这里开始',
                style: TextStyle(fontSize: 12, color: Color(0xFF8A9C95)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (ctx, c) => Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                _service(
                  '智能问诊',
                  '文字、图片与多轮咨询',
                  Icons.forum_outlined,
                  const Color(0xFFE1F0E8),
                  () => widget.onNavigate(1),
                  c.maxWidth,
                ),
                _service(
                  '辅助诊疗',
                  '资料录入与影像分析',
                  Icons.medical_services_outlined,
                  const Color(0xFFE5EDF5),
                  () => widget.onNavigate(2),
                  c.maxWidth,
                ),
                _service(
                  '实时语音',
                  '自然交流与语音转写',
                  Icons.graphic_eq,
                  const Color(0xFFF7EEDC),
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => VoicePage(api: widget.api),
                    ),
                  ),
                  c.maxWidth,
                ),
                _service(
                  '语音总结',
                  '多角色转写与一键转病历',
                  Icons.summarize_outlined,
                  const Color(0xFFE7F2EE),
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => VoiceSummaryPage(api: widget.api),
                    ),
                  ),
                  c.maxWidth,
                ),
                _service(
                  '健康参考',
                  '眼观全身与治疗查询',
                  Icons.favorite_border,
                  const Color(0xFFF1E7EA),
                  () => widget.onNavigate(4),
                  c.maxWidth,
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
          Row(
            children: [
              Expanded(
                child: Text(
                  '最近的报告',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: () => widget.onNavigate(3),
                child: const Text('查看全部 →'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: _reports.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(28),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.folder_open_outlined,
                          size: 38,
                          color: Color(0xFFA0B8AC),
                        ),
                        const SizedBox(width: 18),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '你的第一份报告，从这里开始',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              SizedBox(height: 4),
                              Text(
                                '完成辅助诊疗后，报告会自动归入档案。',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF81978C),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: _reports
                        .take(3)
                        .map(
                          (r) => ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 8,
                            ),
                            leading: const Icon(
                              Icons.article_outlined,
                              color: Color(0xFF4C8E76),
                            ),
                            title: Text(r['title'] ?? '辅助诊疗报告'),
                            subtitle: Text(
                              '${r['patient_name']} · ${r['created_at'].toString().substring(0, 10)}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => widget.onNavigate(3),
                          ),
                        )
                        .toList(),
                  ),
          ),
          const SizedBox(height: 24),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: Color(0xFF8B9F95)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '本系统用于眼科健康咨询与辅助资料整理展示。演示数据有明确标识，分析建议需由专业人员结合实际检查确认。',
                  style: TextStyle(color: Color(0xFF879C91), fontSize: 11),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  Widget _metric(
    String label,
    int count,
    String caption,
    IconData icon,
    int tab,
    double width, {
    VoidCallback? action,
  }) => SizedBox(
    width: width < 540 ? width : (width - 28) / 3,
    child: Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: action ?? () => widget.onNavigate(tab),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: Color(0xFF789083),
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Icon(icon, size: 21, color: const Color(0xFF749E88)),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '$count',
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF244A39),
                ),
              ),
              Text(
                caption,
                style: const TextStyle(fontSize: 11, color: Color(0xFF91A399)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget _service(
    String title,
    String description,
    IconData icon,
    Color color,
    VoidCallback action,
    double width,
  ) => SizedBox(
    width: width < 600 ? (width - 14) / 2 : (width - 42) / 4,
    child: Card(
      child: InkWell(
        onTap: action,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: const Color(0xFF3C6754), size: 25),
              ),
              const SizedBox(height: 17),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                description,
                style: const TextStyle(fontSize: 12, color: Color(0xFF82988B)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
