import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/api.dart';
import '../widgets/deep_thought_card.dart';
import '../widgets/ui.dart';
import 'voice_page.dart';
import 'voice_input.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.api,
    this.initialPrompt,
    this.onTranscriptChanged,
  });
  final Api api;
  final String? initialPrompt;
  final ValueChanged<String>? onTranscriptChanged;
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<Map<String, dynamic>> _messages = [];
  final List<Map<String, dynamic>> _attachments = [];
  final List<String> _lockedFollowups = [];
  List<String> _followUpSuggestions = [];
  List<Map<String, dynamic>> _phenotypes = [];
  List<dynamic> _history = [];
  String? _conversationId;
  String? _error;
  bool _sending = false;
  bool _uploading = false;
  bool _thinkingEnabled = true;
  WebSocketChannel? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    _refreshHistory();
    if (widget.initialPrompt != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send(widget.initialPrompt);
      });
    }
  }

  Future<void> _refreshHistory() async {
    try {
      final result = await widget.api.get('/conversations');
      if (mounted) setState(() => _history = result as List);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _closeStream() {
    _timeout?.cancel();
    _subscription?.cancel();
    _subscription = null;
    _socket?.sink.close();
    _socket = null;
  }

  void _newChat() {
    if (_sending) return;
    _closeStream();
    setState(() {
      _conversationId = null;
      _messages.clear();
      _attachments.clear();
      _lockedFollowups.clear();
      _followUpSuggestions = [];
      _phenotypes = [];
      _error = null;
    });
  }

  Future<void> _openConversation(String id) async {
    if (_sending) return;
    try {
      final detail = await widget.api.get('/conversations/$id');
      if (!mounted) return;
      setState(() {
        _conversationId = id;
        _messages
          ..clear()
          ..addAll(
            (detail['messages'] as List).map((m) {
              final item = Map<String, dynamic>.from(m as Map);
              final imageIds = item['image_ids'];
              if (imageIds is List) {
                item['image_count'] = imageIds.length;
              }
              if (imageIds is String) {
                try {
                  item['image_count'] = (jsonDecode(imageIds) as List).length;
                } catch (_) {
                  item['image_count'] = 0;
                }
              }
              return item;
            }),
          );
        _attachments.clear();
        _error = null;
      });
      _scrollDown();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _pickImage() async {
    if (_attachments.length >= 4) {
      showNotice(context, '每次最多附加 4 张图像');
      return;
    }
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 90,
      );
      if (file == null || !mounted) return;
      setState(() {
        _uploading = true;
        _error = null;
      });
      final uploaded = await widget.api.upload(file, 'fundus');
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(
          () => _attachments.add({
            ...Map<String, dynamic>.from(uploaded),
            'bytes': bytes,
          }),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _armTimeout() {
    _timeout?.cancel();
    _timeout = Timer(
      const Duration(seconds: 60),
      () => _fail('等待回复超时，请检查网络后重新发送。'),
    );
  }

  void _fail(String message) {
    _closeStream();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = message;
      if (_messages.isNotEmpty &&
          _messages.last['role'] == 'assistant' &&
          _messages.last['completed'] != true) {
        _messages.last['interrupted'] = true;
      }
    });
  }

  Future<void> _send([String? prompt]) async {
    final raw = (prompt ?? _input.text).trim();
    final combined = [
      ..._lockedFollowups,
      if (raw.isNotEmpty) raw,
    ].join('\n');
    final text = combined.trim();
    if (_sending || _uploading || text.isEmpty) return;
    setState(() {
      _sending = true;
      _error = null;
      _followUpSuggestions = [];
    });
    try {
      if (_conversationId == null) {
        final conversation = await widget.api.post('/conversations', {
          'title': text.length > 24 ? text.substring(0, 24) : text,
        });
        _conversationId = '${conversation['id']}';
      }
      if (!mounted) return;
      final ids = _attachments.map((a) => '${a['id']}').toList();
      final requestedThinking = _thinkingEnabled;
      setState(() {
        _messages.add({
          'role': 'user',
          'content': text,
          'image_count': ids.length,
        });
        _messages.add({
          'role': 'assistant',
          'content': '',
          'completed': false,
          'deep_thinking': requestedThinking,
        });
        _input.clear();
        _attachments.clear();
        _lockedFollowups.clear();
      });
      _scrollDown();
      final channel = WebSocketChannel.connect(
        widget.api.wsUri('/ws/chat', {'conversation_id': _conversationId!}),
      );
      _socket = channel;
      await channel.ready.timeout(const Duration(seconds: 12));
      if (!mounted) {
        channel.sink.close();
        return;
      }
      _subscription = channel.stream.listen(
        (raw) {
          try {
            final event = jsonDecode(raw as String) as Map<String, dynamic>;
            _armTimeout();
            if (event['type'] == 'delta') {
              if (!mounted) return;
              setState(
                () => _messages.last['content'] =
                    '${_messages.last['content']}${event['text'] ?? ''}',
              );
              _scrollDown();
            } else if (event['type'] == 'done') {
              _closeStream();
              if (mounted) {
                setState(() {
                  _sending = false;
                  _messages.last['mode'] = '${event['mode'] ?? 'demo'}';
                  _messages.last['completed'] = true;
                  if (_messages.length > 1) {
                    _messages[_messages.length - 2]['completed'] = true;
                  }
                  final rawFollowups = event['follow_up_suggestions'];
                  _followUpSuggestions = rawFollowups is List
                      ? rawFollowups
                            .map((e) => '$e'.trim())
                            .where((e) => e.isNotEmpty)
                            .take(3)
                            .toList()
                      : [];
                  final rawPhenotypes = event['phenotypes'];
                  _phenotypes = rawPhenotypes is List
                      ? rawPhenotypes
                            .whereType<Map>()
                            .map((e) => Map<String, dynamic>.from(e))
                            .toList()
                      : [];
                });
                widget.onTranscriptChanged?.call(
                  _messages
                      .skip(1)
                      .where((m) => m['completed'] == true)
                      .map(
                        (m) =>
                            '${m['role'] == 'user' ? '患者补充' : '问诊助手'}：${m['content']}',
                      )
                      .join('\n\n'),
                );
              }
              _refreshHistory();
            } else if (event['type'] == 'error') {
              _fail('${event['message'] ?? '服务暂时不可用，请稍后重试。'}');
            }
          } catch (_) {
            _fail('收到无法解析的回复，请重试。');
          }
        },
        onError: (_) => _fail('连接中断，请检查服务地址和网络后重试。'),
        onDone: () {
          if (_sending) _fail('连接已关闭，本次回复未完成。');
        },
      );
      _armTimeout();
      channel.sink.add(
        jsonEncode({
          'text': text,
          'image_ids': ids,
          'thinking_enabled': _thinkingEnabled,
          'guided_followups': true,
        }),
      );
    } catch (e) {
      _fail('$e');
    }
  }

  Future<void> _showHistory() async {
    await _refreshHistory();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  '历史咨询',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
              ),
              Expanded(
                child: _history.isEmpty
                    ? const EmptyPanel(
                        icon: Icons.forum_outlined,
                        title: '还没有咨询记录',
                        message: '发送第一条问题后，会话会自动保存。',
                      )
                    : ListView.builder(
                        itemCount: _history.length,
                        itemBuilder: (context, index) {
                          final item = _history[index];
                          return ListTile(
                            leading: const Icon(
                              Icons.chat_bubble_outline_rounded,
                            ),
                            title: Text(
                              '${item['title']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(formatDate(item['created_at'])),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _openConversation('${item['id']}');
                            },
                            trailing: IconButton(
                              tooltip: '删除会话',
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 20,
                              ),
                              onPressed: () async {
                                if (!await confirmRemoval(context, '会话') ||
                                    !mounted) {
                                  return;
                                }
                                try {
                                  await widget.api.delete(
                                    '/conversations/${item['id']}',
                                  );
                                  if (_conversationId == '${item['id']}') {
                                    _newChat();
                                  }
                                  await _refreshHistory();
                                  if (sheetContext.mounted) updateSheet(() {});
                                } catch (e) {
                                  if (sheetContext.mounted) {
                                    showNotice(sheetContext, '$e');
                                  }
                                }
                              },
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _closeStream();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 28),
      child: Column(
        children: [
          PageHeader(
            title: widget.initialPrompt == null ? '智能问诊' : '补充问诊',
            subtitle: widget.initialPrompt == null
                ? '把眼健康问题说清楚，一起梳理下一步。'
                : '结合本次患者资料，逐步补充症状与检查信息。',
            trailing: widget.initialPrompt != null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: '历史咨询',
                        onPressed: _sending ? null : _showHistory,
                        icon: const Icon(Icons.history_rounded),
                      ),
                      IconButton(
                        tooltip: '新建咨询',
                        onPressed: _sending ? null : _newChat,
                        icon: const Icon(Icons.add_comment_outlined),
                      ),
                    ],
                  ),
          ),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: QingColors.line),
              ),
              child: _messages.isEmpty
                  ? _welcome()
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(18),
                      itemCount: _messages.length,
                      itemBuilder: (context, index) => _bubble(
                        _messages[index],
                        index == _messages.length - 1,
                      ),
                    ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: InlineNotice(text: _error!, error: true),
            ),
          if (_phenotypes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _phenotypes
                      .map(
                        (p) => Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${p['label']} (${p['hpo_id']})',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
          if (_followUpSuggestions.isNotEmpty && !_sending)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '引导式追问建议（点击锁定补充或直接发送）',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: QingColors.muted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _followUpSuggestions
                          .map(
                            (q) => ActionChip(
                              key: ValueKey('followup-chip-$q'),
                              avatar: const Icon(
                                Icons.add_circle_outline,
                                size: 15,
                                color: QingColors.teal,
                              ),
                              label: Text(
                                q,
                                style: const TextStyle(fontSize: 12),
                              ),
                              onPressed: () {
                                setState(() {
                                  if (!_lockedFollowups.contains(q)) {
                                    _lockedFollowups.add(q);
                                  }
                                });
                              },
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          _composer(),
          const SizedBox(height: 9),
          const Text(
            '辅助参考信息，不能代替眼科医生面诊。',
            style: TextStyle(color: QingColors.muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _welcome() => SingleChildScrollView(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const SizedBox(height: 25),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: QingColors.mint,
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: QingColors.teal,
              size: 38,
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            '你好，我是清眼助手',
            style: TextStyle(
              fontSize: 23,
              color: QingColors.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '描述你的不适、持续时间和既往情况。\n也可以上传图片，帮助完整记录本次咨询。',
            textAlign: TextAlign.center,
            style: TextStyle(color: QingColors.muted, height: 1.8),
          ),
          const SizedBox(height: 28),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children:
                [
                      '长时间看屏幕后眼睛干涩，需要记录哪些症状？',
                      '第一次去眼科就诊，需要准备什么？',
                      '眼底检查和 OCT 检查有什么区别？',
                    ]
                    .map(
                      (text) => ActionChip(
                        label: Text(text, style: const TextStyle(fontSize: 12)),
                        onPressed: () => _send(text),
                        backgroundColor: QingColors.canvas,
                        side: const BorderSide(color: QingColors.line),
                      ),
                    )
                    .toList(),
          ),
          const SizedBox(height: 22),
          if (widget.api.health['ai_configured'] != true)
            const InlineNotice(text: '当前为演示模式：回答用于展示多轮问诊和报告流程，不是真实模型诊断。'),
        ],
      ),
    ),
  );

  Widget _bubble(Map<String, dynamic> message, bool last) {
    final isUser = message['role'] == 'user';
    final content = '${message['content'] ?? ''}';
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 760),
        margin: const EdgeInsets.only(bottom: 18),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isUser ? QingColors.mint : QingColors.canvas,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isUser ? Icons.person_outline : Icons.auto_awesome_outlined,
                  size: 16,
                  color: QingColors.teal,
                ),
                const SizedBox(width: 6),
                Text(
                  isUser ? '我' : '清眼助手',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: QingColors.teal,
                  ),
                ),
                if (!isUser && message['mode'] != null) ...[
                  const SizedBox(width: 8),
                  ModeBadge(mode: '${message['mode']}'),
                ],
                if (message['interrupted'] == true) ...[
                  const SizedBox(width: 8),
                  const Text(
                    '未完成 · 未保存',
                    style: TextStyle(fontSize: 11, color: Colors.orange),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 9),
            if (content.isEmpty && _sending && last)
              const BusyLabel('正在整理回答…')
            else if (content.isEmpty)
              const Text('本次回复未完成。', style: TextStyle(color: QingColors.muted))
            else if (!isUser)
              DeepThoughtMessage(
                content: content,
                deepThinking: message['deep_thinking'] == true,
              )
            else
              MarkdownBody(
                data: content,
                selectable: true,
                styleSheet: MarkdownStyleSheet(
                  p: const TextStyle(
                    fontSize: 14,
                    height: 1.75,
                    color: QingColors.ink,
                  ),
                ),
              ),
            if ((message['image_count'] ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '已附加 ${message['image_count']} 张图像',
                  style: const TextStyle(fontSize: 11, color: QingColors.muted),
                ),
              ),
            if (last && _sending && content.isNotEmpty && !isUser)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: 28,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _composer() => SectionCard(
    padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
    child: Column(
      children: [
        if (_lockedFollowups.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _lockedFollowups
                    .map(
                      (q) => InputChip(
                        label: Text(q, style: const TextStyle(fontSize: 11)),
                        onDeleted: () =>
                            setState(() => _lockedFollowups.remove(q)),
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        if (_attachments.isNotEmpty)
          SizedBox(
            height: 70,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: _attachments
                  .map(
                    (a) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: Image.memory(
                              a['bytes'] as Uint8List,
                              width: 64,
                              height: 64,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _attachments.remove(a)),
                              child: const CircleAvatar(
                                radius: 10,
                                backgroundColor: Colors.white,
                                child: Icon(Icons.close, size: 14),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        TextField(
          controller: _input,
          minLines: 1,
          maxLines: 4,
          maxLength: 4000,
          enabled: !_sending,
          textInputAction: TextInputAction.newline,
          decoration: const InputDecoration(
            hintText: '描述眼部症状，或输入你想了解的问题…',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            counterText: '',
            filled: false,
          ),
        ),
        Wrap(
          spacing: 4,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              tooltip: '上传图像',
              onPressed: _sending || _uploading ? null : _pickImage,
              icon: _uploading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_photo_alternate_outlined, size: 22),
            ),
            IconButton(
              tooltip: '语音转文字',
              onPressed: _sending
                  ? null
                  : () async {
                      final text = await recordTranscription(
                        context,
                        widget.api,
                      );
                      if (text != null && mounted) {
                        _input.text = text;
                      }
                    },
              icon: const Icon(Icons.mic_none_rounded, size: 22),
            ),
            if (MediaQuery.sizeOf(context).width < 470)
              IconButton(
                tooltip: '语音对话',
                onPressed: _sending
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => VoicePage(api: widget.api),
                        ),
                      ),
                icon: const Icon(Icons.graphic_eq, size: 20),
              )
            else
              TextButton.icon(
                onPressed: _sending
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => VoicePage(api: widget.api),
                        ),
                      ),
                icon: const Icon(Icons.graphic_eq, size: 20),
                label: const Text('语音对话'),
              ),
            FilterChip(
              key: const ValueKey('thinking-toggle-chip'),
              selected: _thinkingEnabled,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              avatar: Icon(
                Icons.psychology_outlined,
                size: 16,
                color: _thinkingEnabled ? QingColors.teal : QingColors.muted,
              ),
              label: const Text('深度思考', style: TextStyle(fontSize: 12)),
              onSelected: _sending
                  ? null
                  : (v) => setState(() => _thinkingEnabled = v),
            ),
            if (_sending)
              TextButton.icon(
                onPressed: () => _fail('已停止生成。完整回复不会保存到历史中。'),
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: const Text('停止'),
              )
            else
              FilledButton.icon(
                onPressed: _uploading ? null : _send,
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                label: const Text('发送'),
              ),
          ],
        ),
      ],
    ),
  );
}
