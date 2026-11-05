import 'package:flutter/material.dart';
import '../core/api.dart';
import '../widgets/ui.dart';

class ModelSettingsPage extends StatefulWidget {
  const ModelSettingsPage({super.key, required this.api});
  final Api api;

  @override
  State<ModelSettingsPage> createState() => _ModelSettingsPageState();
}

class _ModelSettingsPageState extends State<ModelSettingsPage> {
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  final _scroll = ScrollController();
  String _source = 'server';
  String _savedSource = 'server';
  bool _loading = true, _busy = false, _hasKey = false, _clearKey = false;
  bool _showKey = false;
  bool _loaded = false;
  String? _error, _notice, _preview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loaded = false;
      _error = null;
    });
    try {
      final value = await widget.api.get('/settings/model');
      if (!mounted) return;
      _url.text = value['base_url'];
      _model.text = value['model'];
      _key.clear();
      setState(() {
        _loaded = true;
        _clearKey = false;
        _notice = _preview = null;
        _source = _savedSource = value['source'];
        _hasKey = value['has_api_key'] == true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Map<String, dynamic> get _payload => {
    'source': _source,
    'base_url': _url.text.trim(),
    'model': _model.text.trim(),
    if (_key.text.trim().isNotEmpty) 'api_key': _key.text.trim(),
    'clear_key': _clearKey,
  };

  Future<void> _submit({required bool test}) async {
    if (!_loaded || _busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = _notice = _preview = null;
    });
    try {
      if (test) {
        final result = await widget.api.post('/settings/model/test', _payload);
        if (mounted) {
          setState(() {
            _notice = '${result['message']} 此次测试没有保存或切换配置。';
            _preview = '${result['preview']}';
          });
        }
      } else {
        final result = await widget.api.patch('/settings/model', _payload);
        await widget.api.refreshHealth();
        if (!mounted) return;
        _key.clear();
        setState(() {
          _hasKey = result['has_api_key'] == true;
          _clearKey = false;
          _savedSource = result['source'];
          _notice = _savedSource == 'custom'
              ? '配置已保存，新问诊与新的生成请求将使用你的模型。'
              : '配置已保存，当前使用${_sourceName(_savedSource)}。自定义内容作为草稿保留。';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      if (mounted && _scroll.hasClients) {
        await _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    }
  }

  String _sourceName(String value) => switch (value) {
    'demo' => '本地演示',
    'custom' => '我的模型服务',
    _ => '服务端默认配置',
  };

  @override
  void dispose() {
    _url.dispose();
    _model.dispose();
    _key.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('模型服务接入')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(20),
                children: [
                  const PageHeader(
                    title: '接入你自己的模型',
                    subtitle: '现在可以继续演示，准备好服务后再填写并启用。',
                  ),
                  if (_error != null) ...[
                    InlineNotice(text: _error!, error: true),
                    TextButton(
                      onPressed: _busy ? null : _load,
                      child: const Text('重新读取已保存配置'),
                    ),
                  ],
                  if (_notice != null) ...[
                    InlineNotice(text: _notice!),
                    if (_preview != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('测试回复：$_preview'),
                      ),
                    const SizedBox(height: 16),
                  ],
                  SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '当前已保存：${_sourceName(_savedSource)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          key: ValueKey(_source),
                          initialValue: _source,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: '文本问诊来源',
                          ),
                          items: ['server', 'demo', 'custom']
                              .map(
                                (v) => DropdownMenuItem(
                                  value: v,
                                  child: Text(_sourceName(v)),
                                ),
                              )
                              .toList(),
                          onChanged: _busy
                              ? null
                              : (v) => setState(() {
                                  _source = v!;
                                  _notice = _preview = null;
                                }),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          '用于智能问诊、报告文字摘要和治疗资料查询。保存后生效，正在生成的回复保持原配置。',
                          style: TextStyle(
                            fontSize: 12,
                            color: QingColors.muted,
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          '自定义服务 · 兼容 Chat Completions 流式接口',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          key: const ValueKey('model-url'),
                          controller: _url,
                          enabled: !_busy,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: '接口基础地址',
                            hintText: 'http://127.0.0.1:8000/v1',
                            helperText:
                                '由后端访问此地址；通常包含 /v1，不含 /chat/completions',
                            helperMaxLines: 2,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          key: const ValueKey('model-name'),
                          controller: _model,
                          enabled: !_busy,
                          decoration: const InputDecoration(
                            labelText: '模型名称',
                            hintText: '填写模型服务提供的准确名称',
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          key: const ValueKey('model-key'),
                          controller: _key,
                          enabled: !_busy && !_clearKey,
                          obscureText: !_showKey,
                          enableSuggestions: false,
                          autocorrect: false,
                          decoration: InputDecoration(
                            labelText: 'API Key（无鉴权服务可留空）',
                            helperText: _hasKey
                                ? '已保存密钥；留空保留，更换地址时需重新填写或清除。'
                                : '仅发送到清眼后端保存，应用不保存或回显密钥。',
                            helperMaxLines: 2,
                            suffixIcon: IconButton(
                              tooltip: _showKey ? '隐藏密钥' : '显示密钥',
                              onPressed: () =>
                                  setState(() => _showKey = !_showKey),
                              icon: Icon(
                                _showKey
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                        ),
                        if (_hasKey)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('清除已保存的密钥'),
                            value: _clearKey,
                            onChanged: _busy
                                ? null
                                : (v) => setState(() => _clearKey = v!),
                          ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            OutlinedButton.icon(
                              onPressed: _busy || !_loaded
                                  ? null
                                  : () => _submit(test: true),
                              icon: const Icon(Icons.network_check),
                              label: const Text('测试连接'),
                            ),
                            FilledButton.icon(
                              onPressed: _busy || !_loaded
                                  ? null
                                  : () => _submit(test: false),
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('保存配置'),
                            ),
                          ],
                        ),
                        if (_busy)
                          const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: LinearProgressIndicator(),
                          ),
                        const SizedBox(height: 14),
                        const Text(
                          '测试只发送固定的连接测试文字，不会提交患者资料。未准备好时，选择本地演示并保存即可。配置仅对当前账户生效。',
                          style: TextStyle(
                            fontSize: 12,
                            color: QingColors.muted,
                            height: 1.7,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '其他服务接入状态',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _capability('图像分析与病灶分割', 'image_configured'),
                        _capability('全身风险模型', 'risk_configured'),
                        _capability('语音转写', 'speech_configured'),
                        _capability('实时语音', 'voice_configured'),
                        const SizedBox(height: 12),
                        const Text(
                          '这些能力使用独立协议，接入说明见项目 docs/model-integration.md。文本模型配置不会自动启用图像分割或语音通话。',
                          style: TextStyle(
                            fontSize: 12,
                            color: QingColors.muted,
                            height: 1.7,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    ),
  );

  Widget _capability(String label, String flag) => ListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    leading: Icon(
      widget.api.health[flag] == true
          ? Icons.check_circle_outline
          : Icons.hourglass_empty,
      color: QingColors.teal,
    ),
    title: Text(label),
    trailing: Text(widget.api.health[flag] == true ? '已配置' : '待接入'),
  );
}
