import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';

import 'app_language.dart';
import 'app_theme.dart';
import 'chat_screen.dart';
import 'dm_service.dart';
import 'friend_service.dart';
import 'media_upload_service.dart';

class ChatGroupScreenPage extends StatefulWidget {
  const ChatGroupScreenPage({super.key});

  @override
  State<ChatGroupScreenPage> createState() => _ChatGroupScreenPageState();
}

class _ChatGroupScreenPageState extends State<ChatGroupScreenPage> {
  final _service = DmService();

  Future<void> _createGroup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const CreateGroupPage()),
    );
  }

  Future<void> _openGroup(
    QueryDocumentSnapshot<Map<String, dynamic>> chat,
  ) async {
    final data = chat.data();
    final memberIds =
        (data['participantIds'] as List<dynamic>?)
            ?.whereType<String>()
            .toList() ??
        const <String>[];
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          chatId: chat.id,
          otherUid: '',
          otherUserName:
              (data['groupName'] as String?) ??
              appText(context, 'Group chat', 'Group စကားဝိုင်း'),
          otherUserPhoto: '',
          isGroupChat: true,
          groupParticipantIds: memberIds,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      appBar: AppBar(
        title: Text(appText(context, 'Chat groups', 'Chat group များ')),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createGroup,
        icon: const Icon(Icons.group_add_outlined),
        label: Text(appText(context, 'Create group', 'Group ဖွဲ့ရန်')),
      ),
      body: uid == null
          ? Center(
              child: Text(
                appText(context, 'Sign in required.', 'အကောင့်ဝင်ပါ။'),
              ),
            )
          : StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
              stream: _service.watchMyChats(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Text(
                      appText(
                        context,
                        'Could not load groups.',
                        'Group များကို ဖတ်မရပါ။',
                      ),
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final groups = snapshot.data!
                    .where((chat) => chat.data()['type'] == 'group')
                    .toList();
                if (groups.isEmpty) {
                  return Center(
                    child: Text(
                      appText(
                        context,
                        'No chat groups yet.',
                        'Chat group မရှိသေးပါ။',
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                  itemCount: groups.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final chat = groups[index];
                    final data = chat.data();
                    final ids =
                        (data['participantIds'] as List<dynamic>?)
                            ?.whereType<String>()
                            .toList() ??
                        const <String>[];
                    final name =
                        (data['groupName'] as String?) ??
                        appText(context, 'Group chat', 'Group စကားဝိုင်း');
                    return Card(
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.groups_outlined),
                        ),
                        title: Text(name),
                        subtitle: Text(
                          '${ids.length} ${appText(context, 'members', 'ယောက်')}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _openGroup(chat),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}

// ==========================================
// 1. Create Chat Group
// ==========================================
class CreateGroupPage extends StatefulWidget {
  const CreateGroupPage({super.key});

  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final _service = DmService();
  final _nameController = TextEditingController();
  final _selectedMemberIds = <String>{};
  late final Future<List<PublicProfile>> _friendsFuture;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _friendsFuture = _loadFriends();
  }

  Future<List<PublicProfile>> _loadFriends() async {
    final overview = await FriendService.loadFriends(_service.currentUid);
    final profiles = await Future.wait(
      overview.friends.map(_service.getPublicProfile),
    );
    return profiles.whereType<PublicProfile>().toList();
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _createGroup() async {
    if (_creating) return;
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(context, 'Enter a group name.', 'Group အမည် ထည့်ပါ။'),
          ),
        ),
      );
      return;
    }
    if (_selectedMemberIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(
              context,
              'Select at least one friend.',
              'မိတ်ဆွေ အနည်းဆုံး ၁ ယောက် ရွေးပါ။',
            ),
          ),
        ),
      );
      return;
    }
    setState(() => _creating = true);
    try {
      final chatId = await _service.createGroupChat(
        name: _nameController.text,
        memberIds: _selectedMemberIds.toList(),
      );
      if (!mounted) return;
      final memberIds = <String>{
        _service.currentUid,
        ..._selectedMemberIds,
      }.toList();
      Navigator.of(context).pushReplacement<void, void>(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            chatId: chatId,
            otherUid: '',
            otherUserName: _nameController.text.trim(),
            otherUserPhoto: '',
            isGroupChat: true,
            groupParticipantIds: memberIds,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(
                context,
                'Could not create group: $error',
                'Group ဖွဲ့မရပါ။ $error',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(appText(context, 'Create group', 'Group ဖွဲ့ရန်')),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _nameController,
              maxLength: 60,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: appText(context, 'Group name', 'Group အမည်'),
                prefixIcon: const Icon(Icons.groups_outlined),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<PublicProfile>>(
              future: _friendsFuture,
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return snapshot.hasError
                      ? Center(
                          child: Text(
                            appText(
                              context,
                              'Could not load friends.',
                              'မိတ်ဆွေစာရင်း ဖတ်မရပါ။',
                            ),
                          ),
                        )
                      : const Center(child: CircularProgressIndicator());
                }
                final friends = snapshot.data!;
                if (friends.isEmpty) {
                  return Center(
                    child: Text(
                      appText(
                        context,
                        'Add friends before creating a group.',
                        'Group မဖွဲ့မီ မိတ်ဆွေများ ထည့်ပါ။',
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: friends.length,
                  itemBuilder: (context, index) {
                    final friend = friends[index];
                    final selected = _selectedMemberIds.contains(friend.uid);
                    return CheckboxListTile(
                      value: selected,
                      onChanged: _creating
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                _selectedMemberIds.add(friend.uid);
                              } else {
                                _selectedMemberIds.remove(friend.uid);
                              }
                            }),
                      secondary: CircleAvatar(
                        backgroundImage: friend.photoUrl == null
                            ? null
                            : NetworkImage(friend.photoUrl!),
                        child: friend.photoUrl == null
                            ? Text(
                                friend.displayName.isEmpty
                                    ? '?'
                                    : friend.displayName.characters.first,
                              )
                            : null,
                      ),
                      title: Text(friend.displayName),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed:
                      _creating ||
                          _nameController.text.trim().isEmpty ||
                          _selectedMemberIds.isEmpty
                      ? null
                      : _createGroup,
                  child: _creating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(appText(context, 'Create', 'ဖွဲ့မည်')),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// 2. Community Group Screen
// ==========================================
class CommunityGroupScreenPage extends StatefulWidget {
  const CommunityGroupScreenPage({super.key});

  @override
  State<CommunityGroupScreenPage> createState() =>
      _CommunityGroupScreenPageState();
}

class _CommunityGroupScreenPageState extends State<CommunityGroupScreenPage> {
  final _searchController = TextEditingController();
  bool _searchMode = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openCreateGroupPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const CreateCommunityGroupPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      appBar: AppBar(
        title: _searchMode
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: appText(context, 'Search groups', 'Group ရှာပါ'),
                  border: InputBorder.none,
                ),
                onChanged: (_) => setState(() {}),
              )
            : Text(appText(context, 'Groups', 'Group များ')),
        actions: [
          IconButton(
            tooltip: appText(context, 'Search', 'ရှာဖွေရန်'),
            icon: Icon(_searchMode ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                _searchMode = !_searchMode;
                if (!_searchMode) _searchController.clear();
              });
            },
          ),
        ],
      ),
      floatingActionButton: uid == null
          ? null
          : FloatingActionButton(
              onPressed: _openCreateGroupPage,
              child: const Icon(Icons.add),
            ),
      body: uid == null
          ? Center(
              child: Text(
                appText(context, 'Sign in required.', 'အကောင့်ဝင်ပါ။'),
              ),
            )
          : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('communityGroups')
                  .orderBy('createdAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final query = _searchController.text.trim().toLowerCase();
                final groups = snapshot.data!.docs.where((group) {
                  if (query.isEmpty) return true;
                  final name =
                      group.data()['name']?.toString().toLowerCase() ?? '';
                  return name.contains(query);
                }).toList();
                if (groups.isEmpty) {
                  return Center(
                    child: Text(
                      appText(context, 'No groups yet.', 'Group မရှိသေးပါ။'),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: groups.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final group = groups[index];
                    final data = group.data();
                    final name = data['name']?.toString() ?? 'Group';
                    final bannerUrl = data['bannerUrl']?.toString() ?? '';
                    final memberIds =
                        (data['memberIds'] as List<dynamic>? ?? const [])
                            .whereType<String>()
                            .toList();
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                CommunityGroupDetailPage(groupId: group.id),
                          ),
                        ),
                        child: Column(
                          children: [
                            Container(
                              height: 150,
                              width: double.infinity,
                              color: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHighest,
                              child: bannerUrl.isEmpty
                                  ? const Icon(Icons.groups_outlined, size: 48)
                                  : Image.network(
                                      bannerUrl,
                                      key: ValueKey<String>(bannerUrl),
                                      fit: BoxFit.cover,
                                    ),
                            ),
                            ListTile(
                              title: Text(name),
                              subtitle: Text(
                                '${memberIds.length} ${appText(context, 'members', 'ယောက်')}',
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}

// ==========================================
// 3. Create Community Group Page
// ==========================================
class CreateCommunityGroupPage extends StatefulWidget {
  const CreateCommunityGroupPage({super.key});

  @override
  State<CreateCommunityGroupPage> createState() =>
      _CreateCommunityGroupPageState();
}

class _CreateCommunityGroupPageState extends State<CreateCommunityGroupPage> {
  final _nameController = TextEditingController();
  final _searchController = TextEditingController();
  XFile? _banner;
  bool _creating = false;
  
  String _privacy = 'Public';
  final _selectedMemberIds = <String>{};
  late final Future<List<PublicProfile>> _friendsFuture;

  @override
  void initState() {
    super.initState();
    _friendsFuture = _loadFriends();
  }

  Future<List<PublicProfile>> _loadFriends() async {
    try {
      final overview = await FriendService.loadFriends(
        FirebaseAuth.instance.currentUser?.uid ?? '',
      );
      final profiles = await Future.wait(
        overview.friends.map(DmService().getPublicProfile),
      );
      return profiles.whereType<PublicProfile>().toList();
    } catch (e) {
      return [];
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pickBanner() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 84,
      maxWidth: 1600,
      maxHeight: 900,
    );
    if (picked == null || !mounted) return;

    final cropped = await ImageCropper().cropImage(
      sourcePath: picked.path,
      maxWidth: 1600,
      maxHeight: 900,
      compressQuality: 88,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Group Banner Crop',
          toolbarColor: appGreen,
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: appGreen,
          statusBarLight: false,
          lockAspectRatio: false,
          freeStyleCropEnabled: true,
          hideBottomControls: false,
        ),
        IOSUiSettings(
          title: 'Group Banner Crop',
          resetAspectRatioEnabled: true,
        ),
      ],
    );
    if (cropped != null && mounted) {
      setState(() => _banner = XFile(cropped.path));
    }
  }

  Future<void> _createGroup() async {
    final name = _nameController.text.trim();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(appText(context, 'Sign in required.', 'အကောင့်ဝင်ပါ။')),
        ),
      );
      return;
    }
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(context, 'Enter a group name.', 'Group အမည် ထည့်ပါ။'),
          ),
        ),
      );
      return;
    }
    setState(() => _creating = true);
    try {
      String? bannerUrl;
      if (_banner != null) {
        bannerUrl = await MediaUploadService.upload(
          _banner!,
          category: 'banner',
        );
      }
      
      final groupId = await DmService().createCommunityGroup(
        name: name,
        bannerUrl: bannerUrl,
      );
      
      if (!mounted) return;
      Navigator.of(context).pop();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CommunityGroupDetailPage(groupId: groupId),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(
                context,
                'Could not create group: $error',
                'Group ဖွဲ့မရပါ: $error',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(appText(context, 'Create Group', 'Group အသစ်ဖွဲ့ရန်')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          GestureDetector(
            onTap: _pickBanner,
            child: Container(
              height: 160,
              width: double.infinity,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
                image: _banner == null
                    ? null
                    : DecorationImage(
                        image: FileImage(File(_banner!.path)),
                        fit: BoxFit.cover,
                      ),
              ),
              child: _banner == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined, size: 36, color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(height: 8),
                        Text(
                          appText(context, 'Add Cover Photo', 'ပုံ Cover ထည့်ရန်'),
                          style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    )
                  : Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: CircleAvatar(
                          backgroundColor: Colors.black54,
                          child: IconButton(
                            icon: const Icon(Icons.edit, size: 18, color: Colors.white),
                            onPressed: _pickBanner,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _nameController,
            maxLength: 60,
            decoration: InputDecoration(
              labelText: appText(context, 'Group Name', 'Group အမည်'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          Text(
            appText(context, 'Privacy', 'ကိုယ်ရေးကာကွယ်မှု'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          RadioListTile<String>(
            title: Text(appText(context, 'Public', 'အများမြင်နိုင်သော')),
            subtitle: Text(appText(context, 'Anyone can see who is in the group.', 'မည်သူမဆို ကြည့်နိုင်သည်။')),
            value: 'Public',
            groupValue: _privacy,
            onChanged: (val) => setState(() => _privacy = val!),
            contentPadding: EdgeInsets.zero,
          ),
          RadioListTile<String>(
            title: Text(appText(context, 'Private', 'သီးသန့်')),
            subtitle: Text(appText(context, 'Only members can see who is in the group.', 'အဖွဲ့ဝင်များသာ ကြည့်နိုင်သည်။')),
            value: 'Private',
            groupValue: _privacy,
            onChanged: (val) => setState(() => _privacy = val!),
            contentPadding: EdgeInsets.zero,
          ),
          const Divider(height: 32),
          Text(
            appText(context, 'Invite Friends', 'မိတ်ဆွေများကို ဖိတ်ခေါ်ရန်'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: appText(context, 'Search friends', 'မိတ်ဆွေများ ရှာရန်'),
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHighest,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<PublicProfile>>(
            future: _friendsFuture,
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()));
              }
              final friends = snapshot.data!;
              final filtered = friends.where((f) => f.displayName.toLowerCase().contains(_searchController.text.toLowerCase())).toList();
              if (filtered.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Text(appText(context, 'No friends found.', 'မိတ်ဆွေ မတွေ့ပါ။')),
                );
              }
              return Column(
                children: filtered.map((friend) {
                  final selected = _selectedMemberIds.contains(friend.uid);
                  return CheckboxListTile(
                    value: selected,
                    onChanged: _creating ? null : (val) {
                      setState(() {
                        if (val == true) {
                          _selectedMemberIds.add(friend.uid);
                        } else {
                          _selectedMemberIds.remove(friend.uid);
                        }
                      });
                    },
                    secondary: CircleAvatar(
                      backgroundImage: friend.photoUrl == null ? null : NetworkImage(friend.photoUrl!),
                      child: friend.photoUrl == null ? Text(friend.displayName.characters.first) : null,
                    ),
                    title: Text(friend.displayName),
                    contentPadding: EdgeInsets.zero,
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _creating || _nameController.text.trim().isEmpty ? null : _createGroup,
              child: _creating
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(appText(context, 'Create Group', 'Group ဖွဲ့မည်'), style: const TextStyle(fontSize: 16)),
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================
// 4. Community Group Detail Page (Post တွေကို လူတိုင်းမြင်နိုင်မယ်)
// ==========================================
class CommunityGroupDetailPage extends StatefulWidget {
  const CommunityGroupDetailPage({super.key, required this.groupId});

  final String groupId;

  @override
  State<CommunityGroupDetailPage> createState() =>
      _CommunityGroupDetailPageState();
}

class _CommunityGroupDetailPageState extends State<CommunityGroupDetailPage> {
  final _postController = TextEditingController();

  DocumentReference<Map<String, dynamic>> get _groupRef => FirebaseFirestore
      .instance
      .collection('communityGroups')
      .doc(widget.groupId);

  @override
  void dispose() {
    _postController.dispose();
    super.dispose();
  }

  Future<void> _requestJoin() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    await _groupRef.collection('joinRequests').doc(uid).set({
      'uid': uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _submitPost() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final text = _postController.text.trim();
    if (uid == null || text.isEmpty) return;
    
    // Member ဖြစ်ပြီးသားဆိုရင် တိုက်ရိုက် approved ပေးလိုက်မယ် (သို့မဟုတ် pending ထားချင်ရင် ပြောင်းနိုင်ပါတယ်)
    await _groupRef.collection('posts').add({
      'text': text,
      'authorId': uid,
      'status': 'approved', // ဒီနေရာမှာ 'pending' လို့ထားရင် Admin က ပြန်စစ်ရပါမယ်
      'createdAt': FieldValue.serverTimestamp(),
    });
    _postController.clear();
    if (mounted) Navigator.of(context).pop();
  }

  void _showPostComposer() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _postController,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: appText(context, 'Write a post...', 'Post ရေးပါ...'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submitPost,
                child: Text(appText(context, 'Submit', 'ပို့မည်')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _groupRef.snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (!snapshot.data!.exists) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: Text(
                appText(context, 'Group not found.', 'Group မရှိပါ။'),
              ),
            ),
          );
        }
        final data = snapshot.data!.data()!;
        final name = data['name']?.toString() ?? 'Group';
        final bannerUrl = data['bannerUrl']?.toString() ?? '';
        final adminId = data['adminId']?.toString();
        final memberIds = (data['memberIds'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toList();
        final isAdmin = uid != null && uid == adminId;
        final isMember = uid != null && memberIds.contains(uid);

        return Scaffold(
          appBar: AppBar(
            title: Text(name),
            actions: [
              if (isAdmin)
                IconButton(
                  tooltip: appText(context, 'Group settings', 'Group settings'),
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          CommunityGroupSettingsPage(groupId: widget.groupId),
                    ),
                  ),
                ),
            ],
          ),
          // 🟢 အဖွဲ့ဝင် (Member) ဖြစ်နေရင် Post တင်ခွင့်ပြုမယ်
          floatingActionButton: isMember
              ? FloatingActionButton(
                  onPressed: _showPostComposer,
                  child: const Icon(Icons.add),
                )
              : null,
          body: Column(
            children: [
              Container(
                height: 180,
                width: double.infinity,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: bannerUrl.isEmpty
                    ? const Icon(Icons.groups_outlined, size: 64)
                    : Image.network(
                        bannerUrl,
                        key: ValueKey<String>(bannerUrl),
                        fit: BoxFit.cover,
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$name · ${memberIds.length} ${appText(context, 'members', 'ယောက်')}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (!isMember)
                      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                        stream: uid == null
                            ? null
                            : _groupRef
                                  .collection('joinRequests')
                                  .doc(uid)
                                  .snapshots(),
                        builder: (context, requestSnapshot) {
                          final requested =
                              requestSnapshot.data?.exists == true;
                          return OutlinedButton(
                            onPressed: requested ? null : _requestJoin,
                            child: Text(
                              requested
                                  ? appText(context, 'Requested', 'တောင်းဆိုပြီး')
                                  : appText(context, 'Join', 'Join'),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: _groupRef
                      .collection('posts')
                      // 🟢 အဖွဲ့ဝင်မဟုတ်တဲ့သူတွေလည်း မြင်နိုင်အောင် approved ဖြစ်တဲ့ Post တွေကို ပြမယ်
                      .where('status', isEqualTo: 'approved')
                      .orderBy('createdAt', descending: true)
                      .snapshots(),
                  builder: (context, postSnapshot) {
                    if (!postSnapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final posts = postSnapshot.data!.docs;
                    if (posts.isEmpty) {
                      return Center(
                        child: Text(
                          appText(
                            context,
                            'No approved posts yet.',
                            'Approved post မရှိသေးပါ။',
                          ),
                        ),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: posts.length,
                      separatorBuilder: (_, __) => const Divider(),
                      itemBuilder: (context, index) {
                        final post = posts[index].data();
                        return Text(post['text']?.toString() ?? '');
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ==========================================
// 5. Community Group Settings Page (Admin Only)
// ==========================================
class CommunityGroupSettingsPage extends StatefulWidget {
  const CommunityGroupSettingsPage({super.key, required this.groupId});

  final String groupId;

  @override
  State<CommunityGroupSettingsPage> createState() =>
      _CommunityGroupSettingsPageState();
}

class _CommunityGroupSettingsPageState
    extends State<CommunityGroupSettingsPage> {
  DocumentReference<Map<String, dynamic>> get _groupRef => FirebaseFirestore
      .instance
      .collection('communityGroups')
      .doc(widget.groupId);

  // 🟢 Admin က Join Request လက်ခံခြင်း
  Future<void> _acceptJoin(String uid) async {
    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(_groupRef);
      final data = snapshot.data() ?? {};
      final members = (data['memberIds'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toSet();
      members.add(uid);
      transaction.update(_groupRef, {'memberIds': members.toList()});
      transaction.delete(_groupRef.collection('joinRequests').doc(uid));
    });
  }

  Future<void> _rejectJoin(String uid) async {
    await _groupRef.collection('joinRequests').doc(uid).delete();
  }

  Future<void> _approvePost(String postId) async {
    await _groupRef.collection('posts').doc(postId).update({
      'status': 'approved',
    });
  }

  Future<void> _rejectPost(String postId) async {
    await _groupRef.collection('posts').doc(postId).delete();
  }

  Future<void> _deleteGroup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(appText(context, 'Delete group?', 'Group ကို ဖျက်မလား?')),
        content: Text(
          appText(
            context,
            'This will permanently delete the group.',
            'ဒီ Group ကို အပြီးတိုင် ဖျက်ပါမည်။',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(appText(context, 'Cancel', 'မဖျက်ပါ')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(appText(context, 'Delete', 'ဖျက်မည်')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final joinRequests = await _groupRef.collection('joinRequests').get();
    final posts = await _groupRef.collection('posts').get();
    final batch = FirebaseFirestore.instance.batch();
    for (final request in joinRequests.docs) {
      batch.delete(request.reference);
    }
    for (final post in posts.docs) {
      batch.delete(post.reference);
    }
    batch.delete(_groupRef);
    await batch.commit();
    if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(appText(context, 'Group settings', 'Group settings')),
          bottom: TabBar(
            tabs: [
              Tab(text: appText(context, 'Join requests', 'Join တောင်းဆိုမှု')),
              Tab(text: appText(context, 'Pending posts', 'Post များ')),
              Tab(text: appText(context, 'Members', 'Members')),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Join Requests Tab
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _groupRef.collection('joinRequests').snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final requests = snapshot.data!.docs;
                if (requests.isEmpty) {
                  return Center(
                    child: Text(
                      appText(context, 'No join requests.', 'Join တောင်းဆိုမှု မရှိပါ။'),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: requests.length,
                  itemBuilder: (context, index) {
                    final uid = requests[index].id;
                    return ListTile(
                      title: Text(uid),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: appText(context, 'Accept', 'လက်ခံ'),
                            onPressed: () => _acceptJoin(uid),
                            icon: const Icon(Icons.check, color: Colors.green),
                          ),
                          IconButton(
                            tooltip: appText(context, 'Reject', 'ပယ်ဖျက်'),
                            onPressed: () => _rejectJoin(uid),
                            icon: const Icon(Icons.close, color: Colors.red),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
            // Pending Posts Tab
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _groupRef
                  .collection('posts')
                  .where('status', isEqualTo: 'pending')
                  .snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final posts = snapshot.data!.docs;
                if (posts.isEmpty) {
                  return Center(
                    child: Text(
                      appText(context, 'No pending posts.', 'Post မရှိသေးပါ။'),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: posts.length,
                  itemBuilder: (context, index) {
                    final post = posts[index];
                    return ListTile(
                      title: Text(post.data()['text']?.toString() ?? ''),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: appText(context, 'Approve', 'လက်ခံ'),
                            onPressed: () => _approvePost(post.id),
                            icon: const Icon(Icons.check, color: Colors.green),
                          ),
                          IconButton(
                            tooltip: appText(context, 'Reject', 'ပယ်ဖျက်'),
                            onPressed: () => _rejectPost(post.id),
                            icon: const Icon(Icons.close, color: Colors.red),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
            // Members Tab
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: _groupRef.snapshots(),
              builder: (context, snapshot) {
                final memberIds =
                    (snapshot.data?.data()?['memberIds'] as List<dynamic>? ??
                            const [])
                        .whereType<String>()
                        .toList();
                return ListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  children: [
                    for (final uid in memberIds)
                      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                        stream: FirebaseFirestore.instance
                            .collection('publicProfiles')
                            .doc(uid)
                            .snapshots(),
                        builder: (context, profileSnapshot) {
                          final profile = profileSnapshot.data?.data() ?? {};
                          return ListTile(
                            leading: const CircleAvatar(
                              child: Icon(Icons.person_outline),
                            ),
                            title: Text(
                              profile['displayName']?.toString() ?? uid,
                            ),
                          );
                        },
                      ),
                    ListTile(
                      leading: const Icon(
                        Icons.delete_outline,
                        color: Colors.red,
                      ),
                      title: Text(
                        appText(context, 'Delete group', 'Group ဖျက်ရန်'),
                        style: const TextStyle(color: Colors.red),
                      ),
                      onTap: _deleteGroup,
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}