import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_language.dart';
import 'app_theme.dart';

class AiLine {
  final String role;
  final String text;

  const AiLine({required this.role, required this.text});
}

class AiChatPage extends StatefulWidget {
  const AiChatPage({super.key});

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  // Android emulator မှာ ကိုယ့်ကွန်ပျူတာရဲ့ localhost ကို 10.0.2.2 လို့သုံးပါ။
  // ဖုန်းအစစ်နဲ့ စမ်းရင် ဒီနေရာကို ကွန်ပျူတာရဲ့ local IP ပြောင်းပါ။
  // ထုတ်လုပ်သုံးစွဲမယ့်အခါ HTTPS server URL သုံးပါ။
  static const String apiUrl = 'http://localhost:3000/api/ai-chat';

  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final List<AiLine> _messages = [
    const AiLine(
      role: 'assistant',
      text: 'မင်္ဂလာပါ။ Suka AI ပါ။ ဘာကူညီပေးရမလဲ?',
    ),
  ];

  String _mode = 'general';
  bool _sending = false;

  final List<Map<String, String>> _modes = const [
    {'id': 'general'},
    {'id': 'writing'},
    {'id': 'study'},
    {'id': 'translate'},
  ];

  Future<void> _sendMessage([String? suggestedText]) async {
    final text = (suggestedText ?? _controller.text).trim();

    if (text.isEmpty || _sending) return;

    setState(() {
      _messages.add(AiLine(role: 'user', text: text));
      _controller.clear();
      _sending = true;
    });
    _scrollToBottom();

    try {
      final response = await http
          .post(
            Uri.parse(apiUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mode': _mode,
              'messages': _messages
                  .map(
                    (message) => {
                      'role': message.role,
                      'content': message.text,
                    },
                  )
                  .toList(),
            }),
          )
          .timeout(const Duration(seconds: 45));

      if (response.statusCode != 200) {
        throw Exception('Server error: ${response.statusCode}');
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final reply = data['reply'] as String?;

      if (reply == null || reply.trim().isEmpty) {
        throw Exception('AI က အဖြေပြန်မပို့နိုင်ခဲ့ပါ။');
      }

      if (!mounted) return;

      setState(() {
        _messages.add(AiLine(role: 'assistant', text: reply.trim()));
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _messages.add(
          const AiLine(
            role: 'assistant',
            text:
                'တောင်းပန်ပါတယ်။ ချိတ်ဆက်မှုမှာ အခက်အခဲရှိနေပါတယ်။ '
                'Backend server အလုပ်လုပ်နေသလား စစ်ဆေးပြီး ပြန်ကြိုးစားပါ။',
          ),
        );
      });
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.auto_awesome, color: appYellow),
            SizedBox(width: 9),
            Text('Suka AI'),
          ],
        ),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 54,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: _modes.map((mode) {
                final selected = _mode == mode['id'];
                final label = switch (mode['id']) {
                  'writing' => appText(context, 'Writing', 'စာရေးကူညီ'),
                  'study' => appText(context, 'Study', 'လေ့လာရေး'),
                  'translate' => appText(context, 'Translate', 'ဘာသာပြန်'),
                  _ => appText(context, 'General', 'အထွေထွေ'),
                };

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: selected,
                    onSelected: (_) {
                      setState(() => _mode = mode['id']!);
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length + (_sending ? 1 : 0),
              itemBuilder: (context, index) {
                if (_sending && index == _messages.length) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        appText(
                          context,
                          'Suka AI is thinking...',
                          'Suka AI စဉ်းစားနေသည်...',
                        ),
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  );
                }

                final message = _messages[index];
                final isUser = message.role == 'user';

                return Align(
                  alignment: isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 310),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: isUser ? appGreen : const Color(0xFF191919),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(message.text),
                  ),
                );
              },
            ),
          ),
          if (_messages.length == 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _promptChip(
                    appText(
                      context,
                      'Help me plan my day',
                      'ဒီနေ့အတွက် အစီအစဉ်ဆွဲပေးပါ',
                    ),
                  ),
                  _promptChip(
                    appText(
                      context,
                      'Make this sound more natural',
                      'ဒီစာကို ပိုသဘာဝကျအောင် ပြင်ပေးပါ',
                    ),
                  ),
                  _promptChip(
                    appText(
                      context,
                      'Explain this simply',
                      'ဒီအကြောင်းကို လွယ်လွယ်ရှင်းပြပါ',
                    ),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                      decoration: InputDecoration(
                        hintText: appText(
                          context,
                          'Ask Suka AI...',
                          'Suka AI ကို မေးပါ...',
                        ),
                        filled: true,
                        fillColor: const Color(0xFF191919),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _sendMessage,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _promptChip(String text) {
    return ActionChip(
      label: Text(text),
      onPressed: _sending ? null : () => _sendMessage(text),
    );
  }
}
