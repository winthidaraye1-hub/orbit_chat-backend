import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';

import 'app_theme.dart';
import 'app_language.dart';
import 'block_service.dart';
import 'blocked_users_page.dart';
import 'friend_service.dart';
import 'media_upload_service.dart';
import 'dm_service.dart';
import 'chat_screen.dart';
import 'group_screen_page.dart';

class _ProfileFriendsData {
  const _ProfileFriendsData({required this.friends, required this.incoming});

  final List<_ProfileFriend> friends;
  final List<_ProfileFriend> incoming;
}

class _ProfileFriend {
  const _ProfileFriend({
    required this.userId,
    required this.displayName,
    required this.photoUrl,
  });

  final String userId;
  final String displayName;
  final String photoUrl;
}

typedef ProfilePostBuilder =
    Widget Function(
      QueryDocumentSnapshot<Map<String, dynamic>> post,
      bool canManage,
    );

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.userId,
    required this.postBuilder,
    this.onSignOut,
  });

  final String userId;
  final ProfilePostBuilder postBuilder;
  final Future<void> Function()? onSignOut;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _uploadingImage = false;
  bool _friendActionInProgress = false;
  bool _blockActionInProgress = false;
  bool _openingChat = false;
  Future<String?>? _privateUsername;
  late Future<_ProfileFriendsData> _friendsFuture;
  Future<FriendStatus>? _friendStatusFuture;
  Future<BlockStatus>? _blockStatusFuture;

  bool get _isOwnProfile =>
      FirebaseAuth.instance.currentUser?.uid == widget.userId;

  @override
  void initState() {
    super.initState();
    _friendsFuture = _loadFriendData();
    if (!_isOwnProfile) {
      _friendStatusFuture = FriendService.getStatus(widget.userId);
      _blockStatusFuture = BlockService.getStatus(widget.userId);
    }
    if (_isOwnProfile) {
      _privateUsername = FirebaseFirestore.instance
          .collection('users')
          .doc(widget.userId)
          .get()
          .then((snapshot) => snapshot.data()?['username']?.toString());
    }
  }

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _friendsFuture = _loadFriendData();
      _friendStatusFuture = _isOwnProfile
          ? null
          : FriendService.getStatus(widget.userId);
      _blockStatusFuture = _isOwnProfile
          ? null
          : BlockService.getStatus(widget.userId);
    }
  }

  Future<_ProfileFriendsData> _loadFriendData() async {
    final overview = await FriendService.loadFriends(widget.userId);
    final friends = await _loadFriendProfiles(overview.friends);
    final incoming = _isOwnProfile
        ? await _loadFriendProfiles(overview.incoming)
        : <_ProfileFriend>[];
    return _ProfileFriendsData(friends: friends, incoming: incoming);
  }

  Future<List<_ProfileFriend>> _loadFriendProfiles(List<String> userIds) async {
    final ids = userIds.toSet().toList();
    final profiles = <String, _ProfileFriend>{};
    final collection = FirebaseFirestore.instance.collection('publicProfiles');

    for (var start = 0; start < ids.length; start += 30) {
      final end = start + 30 < ids.length ? start + 30 : ids.length;
      final snapshot = await collection
          .where(FieldPath.documentId, whereIn: ids.sublist(start, end))
          .get();
      for (final doc in snapshot.docs) {
        final profile = doc.data();
        profiles[doc.id] = _ProfileFriend(
          userId: doc.id,
          displayName: (profile['displayName'] ?? 'BoAungDin User').toString(),
          photoUrl: (profile['photoUrl'] ?? '').toString(),
        );
      }
    }

    final result = <_ProfileFriend>[];
    for (final id in ids) {
      final profile = profiles[id];
      if (profile != null) result.add(profile);
    }
    return result;
  }

  Future<void> _performFriendAction({
    required String userId,
    required String action,
  }) async {
    if (_friendActionInProgress) return;
    setState(() => _friendActionInProgress = true);
    try {
      if (action == 'request') {
        await FriendService.sendRequest(userId);
      } else {
        await FriendService.respond(userId: userId, action: action);
      }
      if (!mounted) return;
      setState(() {
        _friendActionInProgress = false;
        _friendsFuture = _loadFriendData();
        if (!_isOwnProfile) {
          _friendStatusFuture = FriendService.getStatus(widget.userId);
          _blockStatusFuture = BlockService.getStatus(widget.userId);
        }
      });
      _showNotice(switch (action) {
        'request' => 'မိတ်ဆွေတောင်းဆိုမှု ပို့ပြီးပါပြီ။',
        'accept' => 'မိတ်ဆွေတောင်းဆိုမှုကို လက်ခံပြီးပါပြီ။',
        'decline' => 'မိတ်ဆွေတောင်းဆိုမှုကို ပယ်ဖျက်ပြီးပါပြီ။',
        _ => 'မိတ်ဆွေတောင်းဆိုမှုကို ပယ်ဖျက်ပြီးပါပြီ။',
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _friendActionInProgress = false);
      _showNotice('မိတ်ဆွေတောင်းဆိုမှု မအောင်မြင်ပါ: $error');
    }
  }

  void _openFriendProfile(String userId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfilePage(
          userId: userId,
          postBuilder: widget.postBuilder,
          onSignOut: widget.onSignOut,
        ),
      ),
    );
  }

  Future<void> _openChat() async {
    if (_openingChat) return;
    setState(() => _openingChat = true);
    try {
      final profile = await DmService().getPublicProfile(widget.userId);
      if (!mounted) return;
      if (profile == null) {
        _showNotice('Chat ဖွင့်ရန် ပရိုဖိုင်အချက်အလက် မရှိပါ။');
        return;
      }

      final chatId = await DmService().openOrCreateChat(widget.userId);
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
    } catch (error) {
      if (mounted) {
        _showNotice('Chat ဖွင့်မရပါ: $error');
      }
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _toggleBlock() async {
    if (_blockActionInProgress) return;
    final blockStatusFuture = _blockStatusFuture;
    if (blockStatusFuture == null) return;

    try {
      final status = await blockStatusFuture;
      if (!mounted) return;
      if (status.blockedByMe) {
        setState(() => _blockActionInProgress = true);
        await BlockService.unblock(widget.userId);
        if (!mounted) return;
        setState(() {
          _blockActionInProgress = false;
          _blockStatusFuture = BlockService.getStatus(widget.userId);
          _friendStatusFuture = FriendService.getStatus(widget.userId);
          _friendsFuture = _loadFriendData();
        });
        _showNotice('Block ဖြုတ်ပြီးပါပြီ။');
        return;
      }

      final shouldBlock = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('User ကို Block မလား?'),
          content: const Text(
            'Block လုပ်လျှင် သူ့ post များကို feed မှ ဖျောက်ပြီး DM, call နှင့် friend request ကို တားပါမည်။',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('မလုပ်တော့ပါ'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(backgroundColor: appRed),
              child: const Text('Block'),
            ),
          ],
        ),
      );
      if (shouldBlock != true || !mounted) return;

      setState(() => _blockActionInProgress = true);
      await BlockService.block(widget.userId);
      if (!mounted) return;
      setState(() {
        _blockActionInProgress = false;
        _blockStatusFuture = BlockService.getStatus(widget.userId);
        _friendStatusFuture = FriendService.getStatus(widget.userId);
        _friendsFuture = _loadFriendData();
      });
      _showNotice('User ကို Block လုပ်ပြီးပါပြီ။');
    } catch (error) {
      if (!mounted) return;
      setState(() => _blockActionInProgress = false);
      _showNotice('Block ပြုလုပ်၍ မရပါ: $error');
    }
  }

  Widget _buildBlockMenu() {
    final future = _blockStatusFuture;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<BlockStatus>(
      future: future,
      builder: (context, snapshot) => PopupMenuButton<String>(
        tooltip: 'Block user',
        enabled: !_blockActionInProgress,
        onSelected: (_) => _toggleBlock(),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: snapshot.data?.blockedByMe == true ? 'unblock' : 'block',
            child: Row(
              children: [
                Icon(
                  snapshot.data?.blockedByMe == true
                      ? Icons.person_remove_outlined
                      : Icons.block,
                ),
                const SizedBox(width: 10),
                Text(
                  snapshot.data?.blockedByMe == true
                      ? 'Block ဖြုတ်ရန်'
                      : 'User ကို Block လုပ်ရန်',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFriendAction() {
    final future = _friendStatusFuture;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<FriendStatus>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Row(
            children: [
              Text(
                'မိတ်ဆွေအခြေအနေ ဖတ်မရပါ။',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
              TextButton(
                onPressed: () => setState(
                  () => _friendStatusFuture = FriendService.getStatus(
                    widget.userId,
                  ),
                ),
                child: const Text('ပြန်စမ်းရန်'),
              ),
            ],
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }

        final status = snapshot.data!;
        if (status == FriendStatus.friends) {
          return Row(
            children: [
              Expanded(
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: appYellow.withValues(alpha: 0.55),
                    ),
                    color: appYellow.withValues(alpha: 0.08),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.people_alt_outlined,
                        size: 18,
                        color: appYellow,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'မိတ်ဆွေဖြစ်ပြီး',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: _openingChat ? null : _openChat,
                    icon: _openingChat
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.chat_bubble_outline, size: 17),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('စကားပြောရန်'),
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        if (status == FriendStatus.blocked) {
          return const SizedBox.shrink();
        }
        if (status == FriendStatus.outgoing) {
          return Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              const Chip(
                avatar: Icon(Icons.hourglass_top, size: 18),
                label: Text('တောင်းဆိုထားသည်'),
              ),
              TextButton(
                onPressed: _friendActionInProgress
                    ? null
                    : () => _performFriendAction(
                        userId: widget.userId,
                        action: 'cancel',
                      ),
                child: const Text('ပယ်ဖျက်'),
              ),
            ],
          );
        }
        if (status == FriendStatus.incoming) {
          return Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _friendActionInProgress
                    ? null
                    : () => _performFriendAction(
                        userId: widget.userId,
                        action: 'accept',
                      ),
                icon: const Icon(Icons.person_add_alt_1, size: 18),
                label: const Text('လက်ခံမည်'),
              ),
              OutlinedButton(
                onPressed: _friendActionInProgress
                    ? null
                    : () => _performFriendAction(
                        userId: widget.userId,
                        action: 'decline',
                      ),
                child: const Text('ပယ်ဖျက်'),
              ),
            ],
          );
        }
        return FilledButton.icon(
          onPressed: _friendActionInProgress
              ? null
              : () => _performFriendAction(
                  userId: widget.userId,
                  action: 'request',
                ),
          icon: const Icon(Icons.person_add_alt_1, size: 18),
          label: const Text('မိတ်ဆွေတောင်းဆိုရန်'),
        );
      },
    );
  }

  Widget _buildFriendsSection(Color foregroundColor) {
    return FutureBuilder<_ProfileFriendsData>(
      future: _friendsFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            child: Row(
              children: [
                Expanded(child: Text('မိတ်ဆွေစာရင်း ဖတ်မရပါ။')),
                TextButton(
                  onPressed: () =>
                      setState(() => _friendsFuture = _loadFriendData()),
                  child: const Text('ပြန်စမ်းရန်'),
                ),
              ],
            ),
          );
        }
        if (!snapshot.hasData) {
          return const SizedBox(height: 8);
        }

        final data = snapshot.data!;
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                appText(context, 'Friends', 'မိတ်ဆွေများ'),
                style: TextStyle(
                  color: foregroundColor,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              if (data.friends.isEmpty)
                Text(
                  'မိတ်ဆွေမရှိသေးပါ။',
                  style: TextStyle(
                    color: foregroundColor.withValues(alpha: 0.65),
                  ),
                )
              else
                SizedBox(
                  height: 80,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: data.friends.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final friend = data.friends[index];
                      final initial = friend.displayName.trim().isEmpty
                          ? 'S'
                          : String.fromCharCode(
                              friend.displayName.trim().runes.first,
                            ).toUpperCase();
                      return SizedBox(
                        width: 58,
                        child: InkWell(
                          onTap: () => _openFriendProfile(friend.userId),
                          borderRadius: BorderRadius.circular(12),
                          child: Column(
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundImage: friend.photoUrl.isEmpty
                                    ? null
                                    : NetworkImage(friend.photoUrl),
                                child: friend.photoUrl.isEmpty
                                    ? Text(initial)
                                    : null,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                friend.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              if (_isOwnProfile && data.incoming.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'မိတ်ဆွေတောင်းဆိုမှုများ',
                  style: TextStyle(
                    color: foregroundColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final request in data.incoming)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundImage: request.photoUrl.isEmpty
                          ? null
                          : NetworkImage(request.photoUrl),
                      child: request.photoUrl.isEmpty
                          ? Text(
                              request.displayName.trim().isEmpty
                                  ? 'S'
                                  : String.fromCharCode(
                                      request.displayName.trim().runes.first,
                                    ).toUpperCase(),
                            )
                          : null,
                    ),
                    title: Text(
                      request.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Wrap(
                      spacing: 2,
                      children: [
                        IconButton(
                          tooltip: 'လက်ခံမည်',
                          onPressed: _friendActionInProgress
                              ? null
                              : () => _performFriendAction(
                                  userId: request.userId,
                                  action: 'accept',
                                ),
                          icon: const Icon(
                            Icons.check_circle_outline,
                            color: appGreen,
                          ),
                        ),
                        IconButton(
                          tooltip: 'ပယ်ဖျက်',
                          onPressed: _friendActionInProgress
                              ? null
                              : () => _performFriendAction(
                                  userId: request.userId,
                                  action: 'decline',
                                ),
                          icon: const Icon(
                            Icons.cancel_outlined,
                            color: appRed,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyUsername(String username) async {
    try {
      await Clipboard.setData(ClipboardData(text: '@$username'));
      if (!mounted) return;
      _showNotice(
        appText(context, 'Username copied.', 'Username ကူးယူပြီးပါပြီ။'),
      );
    } catch (error) {
      if (!mounted) return;
      _showNotice('Username ကူးမရပါ: $error');
    }
  }

  Widget _buildUsernameRow(String username, Color foregroundColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '@$username',
          style: TextStyle(color: foregroundColor.withValues(alpha: 0.65)),
        ),
        IconButton(
          tooltip: appText(context, 'Copy username', 'Username ကူးရန်'),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          onPressed: () => _copyUsername(username),
          icon: Icon(
            Icons.copy_outlined,
            size: 16,
            color: foregroundColor.withValues(alpha: 0.65),
          ),
        ),
      ],
    );
  }

  Future<void> _uploadProfileImage({required bool banner}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _uploadingImage) return;

    setState(() => _uploadingImage = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 84,
        maxWidth: banner ? 1600 : 1000,
        maxHeight: banner ? 900 : 1000,
      );
      if (picked == null) return;

      final cropped = await ImageCropper().cropImage(
        sourcePath: picked.path,
        maxWidth: banner ? 1600 : 1000,
        maxHeight: banner ? 900 : 1000,
        compressQuality: 88,
        aspectRatio: banner
            ? null
            : const CropAspectRatio(ratioX: 1, ratioY: 1),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: banner ? 'Banner Crop' : 'Profile Photo Crop',
            toolbarColor: appGreen,
            toolbarWidgetColor: Colors.white,
            activeControlsWidgetColor: appGreen,
            statusBarLight: false,
            lockAspectRatio: !banner,
            freeStyleCropEnabled: banner,
            hideBottomControls: false,
          ),
          IOSUiSettings(
            title: banner ? 'Banner Crop' : 'Profile Photo Crop',
            aspectRatioLockEnabled: !banner,
            resetAspectRatioEnabled: banner,
          ),
        ],
      );
      if (cropped == null) return;

      final imageUrl = await MediaUploadService.upload(
        XFile(cropped.path),
        category: banner ? 'banner' : 'avatar',
      );

      final field = banner ? 'bannerUrl' : 'photoUrl';
      await MediaUploadService.saveProfileMedia(
        field: field,
        publicUrl: imageUrl,
      );

      if (!banner) {
        try {
          await user.updatePhotoURL(imageUrl);
        } catch (_) {
          // Firestore profile data remains the source used by the app.
        }
      }
      _showNotice(
        banner ? 'Banner ပုံပြောင်းပြီးပါပြီ။' : 'Profile ပုံပြောင်းပြီးပါပြီ။',
      );
    } catch (error) {
      _showNotice('ပုံတင်မရပါ: $error');
    } finally {
      if (mounted) setState(() => _uploadingImage = false);
    }
  }

  Future<void> _saveProfile({
    required String oldUsername,
    required String displayName,
    required String username,
    required String bio,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('အကောင့်ဝင်ပါ။');

    final cleanName = displayName.trim();
    final cleanBio = bio.trim();
    final oldHandle = oldUsername.trim().toLowerCase();
    final newHandle = username
        .trim()
        .replaceFirst(RegExp(r'^@'), '')
        .toLowerCase();

    if (cleanName.isEmpty || cleanName.length > 40) {
      throw const FormatException('အမည် မှားနေပါသည်။');
    }
    if (!RegExp(r'^[a-zA-Z0-9_]{3,20}$').hasMatch(newHandle)) {
      throw const FormatException('Username မှားနေပါသည်။');
    }

    final firestore = FirebaseFirestore.instance;
    final privateRef = firestore.collection('users').doc(user.uid);
    final publicRef = firestore.collection('publicProfiles').doc(user.uid);
    final newUsernameRef = firestore.collection('usernames').doc(newHandle);
    final oldUsernameRef = oldHandle.isEmpty || oldHandle == newHandle
        ? null
        : firestore.collection('usernames').doc(oldHandle);

    await firestore.runTransaction<void>((transaction) async {
      final newUsernameSnapshot = await transaction.get(newUsernameRef);
      final oldUsernameSnapshot = oldUsernameRef == null
          ? null
          : await transaction.get(oldUsernameRef);
      final privateSnapshot = await transaction.get(privateRef);

      if (newUsernameSnapshot.exists &&
          newUsernameSnapshot.data()?['uid'] != user.uid) {
        throw const FormatException('ဒီ username ကို သုံးပြီးသားပါ။');
      }

      final now = Timestamp.now();
      if (!newUsernameSnapshot.exists) {
        transaction.set(newUsernameRef, {'uid': user.uid, 'createdAt': now});
      }
      if (oldUsernameRef != null && oldUsernameSnapshot!.exists) {
        transaction.delete(oldUsernameRef);
      }

      transaction.set(privateRef, {
        'displayName': cleanName,
        'username': newHandle,
        'bio': cleanBio,
        'email': user.email,
        if (privateSnapshot.data()?['sukaId'] != null)
          'sukaId': privateSnapshot.data()!['sukaId'],
      }, SetOptions(merge: true));
      transaction.set(publicRef, {
        'displayName': cleanName,
        'username': newHandle,
        'bio': cleanBio,
      }, SetOptions(merge: true));
    });

    try {
      await user.updateDisplayName(cleanName);
    } catch (_) {
      // The Firestore profile remains authoritative for displayed names.
    }
  }

  Future<void> _editProfile(Map<String, dynamic> profile) async {
    final nameController = TextEditingController(
      text: (profile['displayName'] ?? '').toString(),
    );
    final usernameController = TextEditingController(
      text: (profile['username'] ?? '').toString(),
    );
    final bioController = TextEditingController(
      text: (profile['bio'] ?? '').toString(),
    );

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          var saving = false;
          String? error;
          return StatefulBuilder(
            builder: (dialogContext, setDialogState) => AlertDialog(
              title: const Text('Profile ပြင်ရန်'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'ပြသမည့်အမည်',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: usernameController,
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: bioController,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: 'Bio'),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(error!, style: const TextStyle(color: appRed)),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.pop(dialogContext, false),
                  child: const Text('မပြင်တော့ပါ'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          setDialogState(() {
                            saving = true;
                            error = null;
                          });
                          try {
                            await _saveProfile(
                              oldUsername: (profile['username'] ?? '')
                                  .toString(),
                              displayName: nameController.text,
                              username: usernameController.text,
                              bio: bioController.text,
                            );
                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext, true);
                            }
                          } catch (e) {
                            if (dialogContext.mounted) {
                              setDialogState(() => error = e.toString());
                            }
                          } finally {
                            if (dialogContext.mounted) {
                              setDialogState(() => saving = false);
                            }
                          }
                        },
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('သိမ်းမည်'),
                ),
              ],
            ),
          );
        },
      );
      if (saved == true) _showNotice('Profile ပြင်ပြီးပါပြီ။');
    } finally {
      nameController.dispose();
      usernameController.dispose();
      bioController.dispose();
    }
  }

  Future<void> _resetPassword() async {
    final email = FirebaseAuth.instance.currentUser?.email;
    if (email == null) return;
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      _showNotice('စကားဝှက်ပြန်သတ်မှတ်ရန် Email ပို့ပြီးပါပြီ။');
    } catch (error) {
      _showNotice('Email ပို့မရပါ: $error');
    }
  }

  Future<void> _resendVerification() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await user.sendEmailVerification();
      _showNotice('အတည်ပြုရန် Email ပို့ပြီးပါပြီ။');
    } catch (error) {
      _showNotice('Email ပို့မရပါ: $error');
    }
  }

  Future<void> _signOut() async {
    if (widget.onSignOut != null) {
      await widget.onSignOut!();
    } else {
      await FirebaseAuth.instance.signOut();
    }
  }

  Future<void> _saveThemeMode(ThemeMode mode) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final previousMode = appThemeMode.value;
    appThemeMode.value = mode;
    try {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'themeMode': mode.name,
      }, SetOptions(merge: true));
    } catch (error) {
      appThemeMode.value = previousMode;
      _showNotice('Theme ပြောင်းမရပါ: $error');
    }
  }

  void _showThemePicker() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(appText(context, 'App theme', 'App Theme')),
        content: ValueListenableBuilder<ThemeMode>(
          valueListenable: appThemeMode,
          builder: (context, selectedMode, _) => SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                value: ThemeMode.light,
                label: Text('Light'),
                icon: Icon(Icons.light_mode_outlined),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                label: Text('Dark'),
                icon: Icon(Icons.dark_mode_outlined),
              ),
            ],
            selected: {selectedMode},
            onSelectionChanged: (selection) {
              final mode = selection.first;
              Navigator.pop(dialogContext);
              _saveThemeMode(mode);
            },
          ),
        ),
      ),
    );
  }

  void _showSettings(Map<String, dynamic> profile, User user) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: 0.78,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(
                  appText(context, 'Edit profile', 'Profile ပြင်ရန်'),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _editProfile(profile);
                },
              ),
              ListTile(
                leading: const Icon(Icons.lock_reset),
                title: Text(
                  appText(context, 'Reset password', 'စကားဝှက် ပြန်သတ်မှတ်ရန်'),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _resetPassword();
                },
              ),
              ListTile(
                leading: Icon(
                  user.emailVerified
                      ? Icons.verified_outlined
                      : Icons.mark_email_unread_outlined,
                ),
                title: Text(
                  user.emailVerified
                      ? appText(context, 'Email verified', 'Email အတည်ပြုပြီး')
                      : appText(context, 'Verify email', 'Email အတည်ပြုရန်'),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  if (!user.emailVerified) _resendVerification();
                },
              ),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: Text(appText(context, 'Theme', 'Theme')),
                subtitle: Text(
                  appThemeMode.value == ThemeMode.dark
                      ? 'Dark Theme'
                      : 'Light Theme',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _showThemePicker();
                },
              ),
              ListTile(
                leading: const Icon(Icons.groups_outlined),
                title: Text(appText(context, 'Chat groups', 'Chat group များ')),
                onTap: () {
                  Navigator.pop(sheetContext);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ChatGroupScreenPage(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.block_outlined, color: appRed),
                title: const Text('Blocked Users'),
                subtitle: const Text('Block လုပ်ထားသော အကောင့်များ'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const BlockedUsersPage(),
                    ),
                  );
                },
              ),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: appRed.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ListTile(
                  leading: const Icon(Icons.logout, color: appRed),
                  title: Text(
                    appText(context, 'Sign out', 'အကောင့်မှ ထွက်ရန်'),
                    style: const TextStyle(
                      color: appRed,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _confirmSignOut();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmSignOut() async {
    final shouldSignOut = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(appText(context, 'Sign out?', 'အကောင့်မှ ထွက်မလား')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(appText(context, 'Cancel', 'မထွက်သေးပါ')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: appRed,
              foregroundColor: Colors.white,
            ),
            child: Text(appText(context, 'Sign out', 'ထွက်မယ်')),
          ),
        ],
      ),
    );
    if (shouldSignOut == true) {
      await _signOut();
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('အကောင့်ဝင်ထားခြင်း မရှိပါ။')),
      );
    }

    final profileStream = FirebaseFirestore.instance
        .collection('publicProfiles')
        .doc(widget.userId)
        .snapshots();
    final postsStream = FirebaseFirestore.instance
        .collection('announcements')
        .where('authorId', isEqualTo: widget.userId)
        .snapshots();
    final foregroundColor = Theme.of(context).colorScheme.onSurface;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        title: Text(appText(context, 'Profile', 'ပရိုဖိုင်')),
        actions: [
          if (_isOwnProfile)
            IconButton(
              tooltip: 'Settings',
              onPressed: () async {
                try {
                  final snapshot = await FirebaseFirestore.instance
                      .collection('publicProfiles')
                      .doc(widget.userId)
                      .get();
                  if (mounted) {
                    _showSettings(snapshot.data() ?? {}, user);
                  }
                } catch (error) {
                  _showNotice('Settings ဖွင့်မရပါ: $error');
                }
              },
              icon: const Icon(Icons.settings_outlined),
            )
          else
            _buildBlockMenu(),
        ],
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: profileStream,
        builder: (context, profileSnapshot) {
          if (profileSnapshot.hasError) {
            return Center(
              child: Text(
                'Profile ဖတ်မရပါ။',
                style: TextStyle(color: foregroundColor.withValues(alpha: 0.7)),
              ),
            );
          }

          final profile = profileSnapshot.data?.data() ?? {};
          final displayName = (profile['displayName'] ?? 'BoAungDin User')
              .toString();
          final username = (profile['username'] ?? '')
              .toString()
              .trim()
              .replaceFirst(RegExp(r'^@'), '');
          final bio = (profile['bio'] ?? '').toString();
          final photoUrl = (profile['photoUrl'] ?? '').toString();
          final bannerUrl = (profile['bannerUrl'] ?? '').toString();
          final initial = displayName.trim().isEmpty
              ? 'S'
              : String.fromCharCode(
                  displayName.trim().runes.first,
                ).toUpperCase();

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 252,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            right: 0,
                            height: 210,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _isOwnProfile && !_uploadingImage
                                  ? () => _uploadProfileImage(banner: true)
                                  : null,
                              child: bannerUrl.isEmpty
                                  ? const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [appYellow, appGreen, appRed],
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                        ),
                                      ),
                                    )
                                  : Image.network(
                                      bannerUrl,
                                      key: ValueKey<String>(bannerUrl),
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) =>
                                          const DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                colors: [
                                                  appYellow,
                                                  appGreen,
                                                  appRed,
                                                ],
                                              ),
                                            ),
                                          ),
                                    ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            bottom: 0,
                            child: Stack(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).scaffoldBackgroundColor,
                                    shape: BoxShape.circle,
                                  ),
                                  child: InkWell(
                                    onTap: _isOwnProfile && !_uploadingImage
                                        ? () =>
                                              _uploadProfileImage(banner: false)
                                        : null,
                                    customBorder: const CircleBorder(),
                                    child: CircleAvatar(
                                      key: ValueKey<String>(photoUrl),
                                      radius: 43,
                                      backgroundColor: const Color(0xFF262626),
                                      backgroundImage: photoUrl.isEmpty
                                          ? null
                                          : NetworkImage(photoUrl),
                                      child: photoUrl.isEmpty
                                          ? Text(
                                              initial,
                                              style: const TextStyle(
                                                color: appYellow,
                                                fontSize: 28,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                                if (_isOwnProfile)
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: IconButton(
                                      tooltip: 'Change profile picture',
                                      onPressed: _uploadingImage
                                          ? null
                                          : () => _uploadProfileImage(
                                              banner: false,
                                            ),
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.black,
                                        foregroundColor: Colors.white,
                                        minimumSize: const Size(32, 32),
                                        maximumSize: const Size(32, 32),
                                        padding: EdgeInsets.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: const Icon(
                                        Icons.camera_alt_outlined,
                                        size: 17,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_isOwnProfile)
                            Positioned(
                              right: 14,
                              bottom: 52,
                              child: IconButton.filledTonal(
                                tooltip: 'Banner ပုံပြောင်းရန်',
                                onPressed: _uploadingImage
                                    ? null
                                    : () => _uploadProfileImage(banner: true),
                                icon: _uploadingImage
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.photo_camera_outlined),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayName,
                            style: TextStyle(
                              color: foregroundColor,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (username.isNotEmpty)
                            _buildUsernameRow(username, foregroundColor)
                          else if (_privateUsername != null)
                            FutureBuilder<String?>(
                              future: _privateUsername,
                              builder: (context, usernameSnapshot) {
                                final savedUsername =
                                    (usernameSnapshot.data ?? '')
                                        .trim()
                                        .replaceFirst(RegExp(r'^@'), '');
                                if (savedUsername.isEmpty) {
                                  return const SizedBox.shrink();
                                }
                                return _buildUsernameRow(
                                  savedUsername,
                                  foregroundColor,
                                );
                              },
                            ),
                          if (!_isOwnProfile) _buildFriendAction(),
                        ],
                      ),
                    ),
                    if (bio.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                        child: Text(
                          bio,
                          style: TextStyle(
                            color: foregroundColor.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                    _buildFriendsSection(foregroundColor),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                      child: Text(
                        'တင်ထားသော Post များ',
                        style: TextStyle(
                          color: foregroundColor,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: postsStream,
                builder: (context, postSnapshot) {
                  if (postSnapshot.hasError) {
                    return const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'ဒီ User ရဲ့ Post တွေကို ဖတ်မရပါ။',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ),
                    );
                  }
                  if (postSnapshot.connectionState == ConnectionState.waiting &&
                      !postSnapshot.hasData) {
                    return const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(28),
                        child: Center(
                          child: CircularProgressIndicator(color: appYellow),
                        ),
                      ),
                    );
                  }

                  final posts = postSnapshot.data?.docs.toList() ?? [];
                  posts.sort((a, b) {
                    final aDate = a.data()['createdAt'];
                    final bDate = b.data()['createdAt'];
                    final aTime = aDate is Timestamp ? aDate : Timestamp(0, 0);
                    final bTime = bDate is Timestamp ? bDate : Timestamp(0, 0);
                    return bTime.compareTo(aTime);
                  });
                  if (posts.isEmpty) {
                    return const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            'Post မတင်ရသေးပါ။',
                            style: TextStyle(color: Colors.white54),
                          ),
                        ),
                      ),
                    );
                  }

                  return SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final post = posts[index];
                      return widget.postBuilder(
                        post,
                        _isOwnProfile &&
                            FirebaseAuth.instance.currentUser?.uid ==
                                widget.userId,
                      );
                    }, childCount: posts.length),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
