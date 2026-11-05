import 'package:flutter/material.dart';
import '../core/api.dart';

Future<void> showServerSettings(BuildContext context, Api api) async {
  final controller = TextEditingController(text: api.baseUrl);
  String? error;
  bool busy = false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('连接服务'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '电脑浏览器使用 127.0.0.1；Android 模拟器使用 10.0.2.2；手机使用电脑的局域网地址。',
              ),
              const SizedBox(height: 18),
              TextField(
                controller: controller,
                decoration: const InputDecoration(
                  labelText: '服务地址',
                  hintText: 'http://127.0.0.1:8765',
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    set(() => busy = true);
                    try {
                      await api.configure(controller.text);
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                      }
                    } catch (e) {
                      set(() {
                        error = e.toString();
                        busy = false;
                      });
                    }
                  },
            child: Text(busy ? '连接中…' : '保存并连接'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
}

class AuthPage extends StatefulWidget {
  final Api api;
  const AuthPage({super.key, required this.api});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  int _mode = 0;
  String _role = 'patient';
  bool _busy = false, _hidden = true, _smsBusy = false;
  String? _error, _smsMessage;
  @override
  void dispose() {
    for (final c in [_username, _password, _name, _phone, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_mode == 0) {
        await widget.api.login(_username.text.trim(), _password.text);
      } else if (_mode == 1) {
        await widget.api.loginSms(_phone.text.trim(), _code.text.trim());
      } else {
        await widget.api.register({
          'username': _username.text.trim(),
          'password': _password.text,
          'name': _name.text.trim(),
          'phone': _phone.text.trim(),
          'role': _role,
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _sms() async {
    if (!RegExp(r'^1[3-9]\d{9}$').hasMatch(_phone.text.trim())) {
      setState(() => _error = '请填写有效的 11 位手机号');
      return;
    }
    setState(() => _smsBusy = true);
    try {
      final data = await widget.api.post('/auth/sms', {
        'phone': _phone.text.trim(),
      });
      if (mounted) {
        setState(
          () => _smsMessage = data['demo_code'] != null
              ? '本地演示验证码：${data['demo_code']}（不会发送短信）'
              : data['message'],
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _smsBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, size) {
          final wide = size.maxWidth > 900;
          final branding = Container(
            padding: EdgeInsets.all(wide ? 56 : 28),
            decoration: BoxDecoration(
              color: const Color(0xFF173F3B),
              borderRadius: BorderRadius.circular(28),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.visibility_outlined,
                      color: Color(0xFFB8E5D6),
                      size: 34,
                    ),
                    SizedBox(width: 12),
                    Text(
                      '清眼',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(width: 12),
                    Text(
                      'QINGYAN',
                      style: TextStyle(
                        color: Color(0xFF99C8BC),
                        letterSpacing: 3,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: wide ? 72 : 28),
                Text(
                  '让每一次眼科咨询\n都有清晰的记录。',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: wide ? 38 : 28,
                    height: 1.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 22),
                const Text(
                  '从症状描述、图像提交，到辅助分析与报告归档，\n用一个工作台连接完整的诊疗流程。',
                  style: TextStyle(color: Color(0xFFB7D2CB), height: 1.9),
                ),
                if (wide) ...[
                  const SizedBox(height: 48),
                  ...[
                    '01   智能问诊 · 多轮交流',
                    '02   图像分析 · 结构化记录',
                    '03   诊疗报告 · 持续管理',
                  ].map(
                    (s) => Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Text(
                        s,
                        style: const TextStyle(
                          color: Color(0xFFDAEDE7),
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 30),
                const Text(
                  '基于 Flutter 的智慧眼科辅助诊疗系统',
                  style: TextStyle(color: Color(0xFF91B8AD), fontSize: 12),
                ),
              ],
            ),
          );
          final login = ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _mode == 2 ? '创建你的清眼账户' : '欢迎来到清眼',
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('把咨询与记录整理在一起，关注每一步眼健康。'),
                  const SizedBox(height: 28),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('密码登录')),
                      ButtonSegment(value: 1, label: Text('验证码')),
                      ButtonSegment(value: 2, label: Text('注册')),
                    ],
                    selected: {_mode},
                    showSelectedIcon: false,
                    onSelectionChanged: _busy
                        ? null
                        : (s) => setState(() {
                            _mode = s.first;
                            _error = null;
                            _smsMessage = null;
                          }),
                  ),
                  const SizedBox(height: 24),
                  if (_mode != 1) ...[
                    TextFormField(
                      key: const ValueKey('username'),
                      controller: _username,
                      decoration: const InputDecoration(
                        labelText: '用户名',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                      validator: (v) =>
                          (v ?? '').trim().length < 3 ? '用户名至少 3 个字符' : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('password'),
                      controller: _password,
                      obscureText: _hidden,
                      decoration: InputDecoration(
                        labelText: '密码',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => _hidden = !_hidden),
                          icon: Icon(
                            _hidden
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                        ),
                      ),
                      validator: (v) =>
                          (v ?? '').length < 8 ? '密码至少 8 个字符' : null,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_mode == 2) ...[
                    TextFormField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: '姓名 / 昵称'),
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? '请输入姓名或昵称' : null,
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: _role,
                      items: const [
                        DropdownMenuItem(value: 'patient', child: Text('个人用户')),
                        DropdownMenuItem(
                          value: 'doctor',
                          child: Text('医生学习角色'),
                        ),
                      ],
                      onChanged: (v) => setState(() => _role = v!),
                      decoration: const InputDecoration(labelText: '使用角色'),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_mode != 0) ...[
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: '手机号'),
                      validator: (v) =>
                          RegExp(r'^1[3-9]\d{9}$').hasMatch(v ?? '')
                          ? null
                          : '请输入有效的 11 位手机号',
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_mode == 1) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _code,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: '验证码'),
                            validator: (v) =>
                                (v ?? '').length == 6 ? null : '请输入 6 位验证码',
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: _smsBusy ? null : _sms,
                          child: Text(_smsBusy ? '获取中…' : '获取验证码'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_smsMessage != null)
                      Text(
                        _smsMessage!,
                        style: const TextStyle(
                          color: Color(0xFF18776B),
                          fontSize: 12,
                        ),
                      ),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            _mode == 2 ? '注册并开始使用' : '进入清眼',
                            style: const TextStyle(fontSize: 16),
                          ),
                  ),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF3EF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '体验演示账户',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Text(
                          'student  /  Demo@2026',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 14,
                          ),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () {
                                  setState(() {
                                    _mode = 0;
                                    _username.text = 'student';
                                    _password.text = 'Demo@2026';
                                  });
                                },
                          child: const Text('填入演示账户 →'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: widget.api.health['status'] == 'offline'
                            ? Colors.orange
                            : const Color(0xFF258F78),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.api.health['status'] == 'offline'
                              ? '服务未连接'
                              : '服务已连接 · ${widget.api.health['mode'] == 'live' ? 'AI已接入' : '本地演示'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            showServerSettings(context, widget.api),
                        child: const Text('连接设置'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
          return SingleChildScrollView(
            padding: EdgeInsets.all(wide ? 40 : 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1250),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: branding),
                          const SizedBox(width: 64),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              child: login,
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [branding, const SizedBox(height: 32), login],
                      ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
