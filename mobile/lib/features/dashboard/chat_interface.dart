import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme.dart';
import '../../core/network/dio_client.dart';
import '../auth/auth_repository.dart';

class _ChatMsg {
  final String role; // 'user' | 'twin'
  final String content;
  const _ChatMsg({required this.role, required this.content});
}

class ChatInterfaceWidget extends ConsumerStatefulWidget {
  const ChatInterfaceWidget({super.key});

  @override
  ConsumerState<ChatInterfaceWidget> createState() => _ChatInterfaceWidgetState();
}

class _ChatInterfaceWidgetState extends ConsumerState<ChatInterfaceWidget> {
  final _ctrl = TextEditingController();
  final List<_ChatMsg> _messages = [
    const _ChatMsg(
      role: 'twin',
      content: "Hello! I'm your PhysioTwin. Ask me about your biomechanical trends, asymmetry, or recovery readiness.",
    ),
  ];
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    try {
      final hist = await ref.read(apiClientProvider).getChatHistory(uid);
      if (hist.isNotEmpty && mounted) {
        setState(() {
          _messages
            ..clear()
            ..addAll(hist.map((m) => _ChatMsg(role: m['role']?.toString() ?? 'twin', content: m['content']?.toString() ?? '')));
        });
      }
    } catch (_) {}
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    _ctrl.clear();
    setState(() {
      _messages.add(_ChatMsg(role: 'user', content: text));
      _sending = true;
    });

    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    final apiMsgs = _messages
        .map((m) => {'role': m.role == 'twin' ? 'assistant' : 'user', 'content': m.content})
        .toList();

    try {
      final reply = await ref.read(apiClientProvider).chatWithTwin(uid, apiMsgs);
      if (mounted) {
        setState(() => _messages.add(_ChatMsg(role: 'twin', content: reply)));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _messages.add(const _ChatMsg(role: 'twin', content: 'Unable to reach Groq AI engine right now.')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _clear() async {
    final uid = ref.read(authProvider).user?.uid ?? 'test-user';
    await ref.read(apiClientProvider).clearChatHistory(uid).catchError((_) {});
    if (mounted) {
      setState(() {
        _messages
          ..clear()
          ..add(const _ChatMsg(role: 'twin', content: 'Chat cleared. Ask anything about your Digital Twin!'));
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Interactive AI Twin', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            TextButton(onPressed: _clear, child: const Text('Clear', style: TextStyle(color: AppColors.red, fontSize: 12))),
          ],
        ),
        SizedBox(
          height: 240,
          child: ListView.builder(
            itemCount: _messages.length,
            itemBuilder: (_, i) {
              final m = _messages[i];
              final isUser = m.role == 'user';
              return Align(
                alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(10),
                  constraints: const BoxConstraints(maxWidth: 280),
                  decoration: BoxDecoration(
                    color: isUser ? AppColors.primary : AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: isUser ? null : Border.all(color: AppColors.border),
                  ),
                  child: Text(m.content, style: const TextStyle(fontSize: 13)),
                ),
              );
            },
          ),
        ),
        if (_sending) const LinearProgressIndicator(minHeight: 2),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: 'Ask your Digital Twin...', isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(onPressed: _send, icon: const Icon(Icons.send_rounded, size: 18)),
          ],
        ),
      ],
    );
  }
}
