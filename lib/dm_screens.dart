import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'block_service.dart';
import 'dm_service.dart';
import 'chat_screen.dart';
import 'app_language.dart';
import 'app_theme.dart';

const _dmBackground = Color(0xFF000000);
const _dmCard = Color(0xFF151515);

class DmInboxPage extends StatefulWidget {
  const DmInboxPage({super.key});

  @override
  State<DmInboxPage> createState() => _DmInboxPageState();
}

class _DmInboxPageState extends State<DmInboxPage> {
  final _service = DmService();
  final _usernameController = TextEditingController();
  PublicProfile? _foundProfile;
  bool _searching = false;
  bool _openingChat = false;
  String? _searchMessage;
  late Future<Set<String>> _blockedPeersFuture;

  @override
  void initState() {
    super.initState();
    _blockedPeersFuture = _loadBlockedPeers();
  }

  Future<Set<String>> _loadBlockedPeers() async {
    try {
      return (await BlockService.load()).blockedPeers;
    } catch (error) {
      debugPrint(
        'Block settings could not be loaded; chats remain visible: $error',
      );
      return const <String>{};
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    super.dispose();
  }

  Future<void> _searchUser() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _foundProfile = null;
      _searchMessage = null;
    });
    try {
      final profile = await _service.findByUsername(_usernameController.text);
      if (!mounted) return;
      setState(() {
        _foundProfile = profile;
        _searchMessage = profile == null
            ? appText(
                context,
                'No account found for this username.',
                'ဒီ username နဲ့ အကောင့်မတွေ့ပါ။',
              )
            : null;
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _searchMessage = e.message);
    } catch (error) {
      if (mounted) {
        setState(
          () => _searchMessage = appText(
            context,
            'Could not search: $error',
            'ရှာမရပါ။ $error',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _openChat(PublicProfile profile) async {
    setState(() => _openingChat = true);
    try {
      final chatId = await _service.openOrCreateChat(profile.uid);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            chatId: chatId,
            otherUid: profile.uid,
            otherUserName: profile.displayName,
            otherUserPhoto: profile.photoUrl ?? '',
          ),
        ),
      );
      if (mounted) {
        setState(() {
          _blockedPeersFuture = _loadBlockedPeers();
        });
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          appText(
            context,
            'Could not open chat: $error',
            'Chat ဖွင့်မရပါ။ $error',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  // 👇 စကားဝိုင်း (Chat) နဲ့ စာတွေကို ဖျက်တဲ့ Function အသစ်
  Future<void> _deleteChat(String chatId) async {
    try {
      final chatRef = FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId);

      // ၁။ စာတွေ (Messages) ကို အရင်ဖျက်မယ်
      final messages = await chatRef.collection('messages').get();
      for (var doc in messages.docs) {
        await doc.reference.delete();
      }

      // ၂။ စကားဝိုင်း Document ကို ဖျက်မယ်
      await chatRef.delete();

      // ၃။ အောင်မြင်ကြောင်း အသိပေးမယ်
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(
                context,
                'Chat and messages deleted.',
                'စကားဝိုင်းနှင့် စာများကို ဖျက်လိုက်ပါပြီ။',
              ),
            ),
            backgroundColor: appGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(context, 'Could not delete: $e', 'ဖျက်၍ မရပါ။ $e'),
            ),
            backgroundColor: appRed,
          ),
        );
      }
    }
  }

  // 👇 ဖိထားရင် ပေါ်လာမယ့် Menu
  void _showDeleteMenu(String chatId, String chatName) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _dmCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  chatName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const Divider(color: Colors.white12),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: appRed),
                title: Text(
                  appText(context, 'Delete chat', 'စကားဝိုင်း ဖျက်မည်'),
                  style: const TextStyle(color: appRed),
                ),
                onTap: () {
                  Navigator.pop(context); // Menu ကို ပိတ်
                  _deleteChat(chatId); // ဖျက်တဲ့ Function ကို ခေါ်
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _dmBackground,
      appBar: AppBar(
        backgroundColor: _dmBackground,
        foregroundColor: Colors.white,
        title: Text(
          appText(context, 'Chats', 'စကားဝိုင်းများ'),
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    appText(
                      context,
                      'Find people by username',
                      'Username နဲ့ရှာပါ',
                    ),
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _usernameController,
                          style: const TextStyle(color: Colors.white),
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _searchUser(),
                          decoration: InputDecoration(
                            hintText: '@username',
                            hintStyle: const TextStyle(color: Colors.white38),
                            prefixIcon: const Icon(
                              Icons.alternate_email,
                              color: Colors.white54,
                            ),
                            filled: true,
                            fillColor: _dmCard,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(15),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      SizedBox(
                        height: 52,
                        child: FilledButton(
                          onPressed: _searching ? null : _searchUser,
                          style: FilledButton.styleFrom(
                            backgroundColor: appYellow,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                          ),
                          child: _searching
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.search),
                        ),
                      ),
                    ],
                  ),
                  if (_searchMessage != null) ...[
                    const SizedBox(height: 9),
                    Text(
                      _searchMessage!,
                      style: const TextStyle(color: appRed),
                    ),
                  ],
                  if (_foundProfile != null) ...[
                    const SizedBox(height: 11),
                    _ProfileResultCard(
                      profile: _foundProfile!,
                      busy: _openingChat,
                      onMessage: () => _openChat(_foundProfile!),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  appText(context, 'Recent chats', 'မကြာသေးမီက စကားဝိုင်းများ'),
                  style: TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<Set<String>>(
                future: _blockedPeersFuture,
                builder: (context, blockedSnapshot) {
                  if (blockedSnapshot.hasError) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const _EmptyState(
                            icon: Icons.cloud_off_outlined,
                            text: 'Block စာရင်း ဖတ်မရပါ။',
                          ),
                          TextButton(
                            onPressed: () {
                              setState(
                                () => _blockedPeersFuture = _loadBlockedPeers(),
                              );
                            },
                            child: const Text('ပြန်စမ်းရန်'),
                          ),
                        ],
                      ),
                    );
                  }
                  if (!blockedSnapshot.hasData) {
                    return const Center(
                      child: CircularProgressIndicator(color: appYellow),
                    );
                  }
                  return StreamBuilder<
                    List<QueryDocumentSnapshot<Map<String, dynamic>>>
                  >(
                    stream: _service.watchMyChats(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return _EmptyState(
                          icon: Icons.cloud_off_outlined,
                          text: appText(
                            context,
                            'Could not load chats. Check Firestore rules.',
                            'စကားဝိုင်းများ မဖွင့်နိုင်ပါ။ Firestore Rules ကိုစစ်ပါ။',
                          ),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(color: appYellow),
                        );
                      }
                      final blockedPeers = blockedSnapshot.data!;
                      final chats = snapshot.data!.where((chat) {
                        if (chat.data()['type'] == 'group') return true;
                        final ids =
                            (chat.data()['participantIds'] as List<dynamic>?)
                                ?.whereType<String>()
                                .toList() ??
                            <String>[];
                        final otherIds = ids
                            .where((uid) => uid != _service.currentUid)
                            .toList();
                        return otherIds.length == 1 &&
                            !blockedPeers.contains(otherIds.first);
                      }).toList();
                      if (chats.isEmpty) {
                        return _EmptyState(
                          icon: Icons.forum_outlined,
                          text: appText(
                            context,
                            'No chats yet. Search for someone by username to start a conversation.',
                            'စကားဝိုင်း မရှိသေးပါ။ Username နဲ့ လူတစ်ယောက်ကို ရှာပြီး စတင်စကားပြောပါ။',
                          ),
                        );
                      }
                      return ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                        itemCount: chats.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final chat = chats[index];
                          final data = chat.data();
                          final ids =
                              (data['participantIds'] as List<dynamic>?)
                                  ?.whereType<String>()
                                  .toList() ??
                              <String>[];
                          final otherIds = ids
                              .where((uid) => uid != _service.currentUid)
                              .toList();
                          if (data['type'] == 'group') {
                            final name =
                                (data['groupName'] as String?) ??
                                appText(
                                  context,
                                  'Group chat',
                                  'Group စကားဝိုင်း',
                                );
                            return InkWell(
                              onLongPress: () => _showDeleteMenu(chat.id, name),
                              borderRadius: BorderRadius.circular(17),
                              child: ListTile(
                                onTap: () => _openExistingGroup(chat, ids),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(17),
                                ),
                                tileColor: _dmCard,
                                leading: const CircleAvatar(
                                  child: Icon(Icons.groups_outlined),
                                ),
                                title: Text(
                                  name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  '${ids.length} ${appText(context, 'members', 'ယောက်')} · '
                                  '${data['lastMessage'] ?? ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white54),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right,
                                  color: Colors.white38,
                                ),
                              ),
                            );
                          }
                          if (otherIds.isEmpty) return const SizedBox.shrink();
                          final otherUid = otherIds.first;

                          return FutureBuilder<PublicProfile?>(
                            future: _service.getPublicProfile(otherUid),
                            builder: (context, profileSnapshot) {
                              final profile = profileSnapshot.data;
                              final data = chat.data();
                              final preview =
                                  (data['lastMessage'] as String?) ??
                                  appText(
                                    context,
                                    'Start a conversation',
                                    'စကားဝိုင်းကို စတင်ပါ',
                                  );
                              final displayName =
                                  profile?.displayName ??
                                  appText(context, 'User', 'အသုံးပြုသူ');

                              return InkWell(
                                onLongPress: () =>
                                    _showDeleteMenu(chat.id, displayName),
                                borderRadius: BorderRadius.circular(17),
                                child: ListTile(
                                  onTap: profile == null
                                      ? null
                                      : () => _openExistingChat(chat, profile),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(17),
                                  ),
                                  tileColor: _dmCard,
                                  leading: _Avatar(
                                    name: profile?.displayName ?? '?',
                                    imageUrl: profile?.photoUrl,
                                    // 👇 isOnline ကို ဒီနေရာမှာ ထည့်ပါ
                                    isOnline: profile?.isOnline ?? false,
                                  ),
                                  title: Text(
                                    displayName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    profile == null
                                        ? appText(
                                            context,
                                            'Loading profile…',
                                            'အကောင့်အချက်အလက် ဖတ်နေသည်…',
                                          )
                                        : '@${profile.username} · $preview',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white54,
                                    ),
                                  ),
                                  trailing: const Icon(
                                    Icons.chevron_right,
                                    color: Colors.white38,
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openExistingChat(
    QueryDocumentSnapshot<Map<String, dynamic>> chat,
    PublicProfile profile,
  ) async {
    if (_openingChat) return;
    setState(() => _openingChat = true);
    try {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            chatId: chat.id,
            otherUserName: profile.displayName,
            otherUid: profile.uid,
            otherUserPhoto: profile.photoUrl ?? '',
          ),
        ),
      );
      if (mounted) {
        setState(() {
          _blockedPeersFuture = _loadBlockedPeers();
        });
      }
    } catch (error) {
      if (mounted) _showMessage('Chat ဖွင့်မရပါ။ $error');
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _openExistingGroup(
    QueryDocumentSnapshot<Map<String, dynamic>> chat,
    List<String> participantIds,
  ) async {
    if (_openingChat) return;
    setState(() => _openingChat = true);
    final name =
        (chat.data()['groupName'] as String?) ??
        appText(context, 'Group chat', 'Group စကားဝိုင်း');
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            chatId: chat.id,
            otherUid: '',
            otherUserName: name,
            otherUserPhoto: '',
            isGroupChat: true,
            groupParticipantIds: participantIds,
          ),
        ),
      );
    } catch (error) {
      if (mounted) _showMessage('Group chat ဖွင့်မရပါ။ $error');
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }
}

class _ProfileResultCard extends StatelessWidget {
  const _ProfileResultCard({
    required this.profile,
    required this.busy,
    required this.onMessage,
  });

  final PublicProfile profile;
  final bool busy;
  final VoidCallback onMessage;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: _dmCard,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: appYellow.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          _Avatar(
            name: profile.displayName,
            imageUrl: profile.photoUrl,
            isOnline: profile
                .isOnline, // 👈 Search လုပ်တဲ့အခါပါ ပြချင်ရင် ဒီမှာထည့်ပါ
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile.displayName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '@${profile.username} · ${profile.sukaId}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          FilledButton.tonalIcon(
            onPressed: busy ? null : onMessage,
            icon: busy
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chat_bubble_outline, size: 17),
            label: Text(appText(context, 'Message', 'စကားပြောမယ်')),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, this.imageUrl, this.isOnline = false});

  final String name;
  final String? imageUrl;
  final bool isOnline; // 👈 အွန်လိုင်းရှိမရှိ သိဖို့ ထည့်ထားတယ်

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty
        ? 'S'
        : String.fromCharCode(name.runes.first).toUpperCase();

    return Stack(
      children: [
        CircleAvatar(
          radius: 23,
          backgroundColor: appYellow.withValues(alpha: 0.24),
          backgroundImage: imageUrl == null || imageUrl!.isEmpty
              ? null
              : NetworkImage(imageUrl!),
          child: imageUrl == null || imageUrl!.isEmpty
              ? Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                )
              : null,
        ),
        // 👇 အွန်လိုင်းအစက်လေး ပြသခြင်း
        Positioned(
          bottom: 0,
          right: 0,
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              // isOnline ဖြစ်ရင် အစိမ်းရောင်၊ မဟုတ်ရင် အမဲ/အမှောင်ရောင်
              color: isOnline ? appGreen : const Color(0xFF4B4B4B),
              shape: BoxShape.circle,
              border: Border.all(color: _dmBackground, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white38, size: 42),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }
}
