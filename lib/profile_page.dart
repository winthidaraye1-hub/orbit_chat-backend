import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'app_theme.dart';
import 'app_language.dart';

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
  static const _cloudinaryCloudName = 'bz0rtmxx';
  static const _cloudinaryUploadPreset = 'sukachat_images';

  bool _uploadingImage = false;
  Future<String?>? _privateUsername;

  bool get _isOwnProfile =>
      FirebaseAuth.instance.currentUser?.uid == widget.userId;

  @override
  void initState() {
    super.initState();
    if (_isOwnProfile) {
      _privateUsername = FirebaseFirestore.instance
          .collection('users')
          .doc(widget.userId)
          .get()
          .then((snapshot) => snapshot.data()?['username']?.toString());
    }
  }

  void _showNotice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _uploadProfileImage({required bool banner}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _uploadingImage) return;

    setState(() => _uploadingImage = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 84,
        maxWidth: banner ? 2000 : 1200,
        maxHeight: banner ? 1200 : 1200,
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      if (bytes.length > 8 * 1024 * 1024) {
        throw const FormatException('ပုံဖိုင်အရွယ်အစား ၈ MB ထက်မကြီးရပါ။');
      }

      final mimeType = picked.mimeType ?? 'image/jpeg';
      if (!mimeType.startsWith('image/')) {
        throw const FormatException('ဓာတ်ပုံဖိုင်ကိုသာ ရွေးချယ်ပါ။');
      }

      final uploadUri = Uri.parse(
        'https://api.cloudinary.com/v1_1/$_cloudinaryCloudName/upload',
      );
      final request = http.MultipartRequest('POST', uploadUri)
        ..fields['upload_preset'] = _cloudinaryUploadPreset
        ..files.add(
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename:
                '${banner ? 'banner' : 'avatar'}_${user.uid}_${DateTime.now().millisecondsSinceEpoch}',
          ),
        );
      final response = await request.send();
      final responseBody = await response.stream.bytesToString();
      if (response.statusCode != 200) {
        throw Exception('ပုံတင်မှု မအောင်မြင်ပါ (${response.statusCode})');
      }

      final result = jsonDecode(responseBody) as Map<String, dynamic>;
      final imageUrl = result['secure_url'] as String?;
      if (imageUrl == null || imageUrl.isEmpty) {
        throw Exception('ပုံလင့်ခ် မရရှိပါ။');
      }

      final field = banner ? 'bannerUrl' : 'photoUrl';
      final firestore = FirebaseFirestore.instance;
      final batch = firestore.batch();
      batch.set(firestore.collection('users').doc(user.uid), {
        field: imageUrl,
      }, SetOptions(merge: true));
      batch.set(firestore.collection('publicProfiles').doc(user.uid), {
        field: imageUrl,
      }, SetOptions(merge: true));
      await batch.commit();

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
      backgroundColor: Theme.of(context).colorScheme.surface,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(appText(context, 'Edit profile', 'Profile ပြင်ရန်')),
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
              leading: const Icon(Icons.logout, color: appRed),
              title: Text(
                appText(context, 'Sign out', 'အကောင့်မှ ထွက်ရန်'),
                style: const TextStyle(color: appRed),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _confirmSignOut();
              },
            ),
          ],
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
            ),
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
                    Stack(
                      children: [
                        SizedBox(
                          width: double.infinity,
                          height: 210,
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
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [appYellow, appGreen, appRed],
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                        Positioned(
                          left: 16,
                          top: 16,
                          child: Stack(
                            children: [
                              CircleAvatar(
                                radius: 43,
                                backgroundColor: const Color(0xFF26362E),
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
                              if (_isOwnProfile)
                                Positioned(
                                  right: 0,
                                  bottom: 0,
                                  child: InkWell(
                                    onTap: _uploadingImage
                                        ? null
                                        : () => _uploadProfileImage(
                                            banner: false,
                                          ),
                                    borderRadius: BorderRadius.circular(20),
                                    child: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: const BoxDecoration(
                                        color: appYellow,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.camera_alt_outlined,
                                        color: Colors.white,
                                        size: 15,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (_isOwnProfile)
                          Positioned(
                            right: 14,
                            bottom: 14,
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
                            Text(
                              '@$username',
                              style: TextStyle(
                                color: foregroundColor.withValues(alpha: 0.65),
                              ),
                            )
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
                                return Text(
                                  '@$savedUsername',
                                  style: TextStyle(
                                    color: foregroundColor.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                );
                              },
                            ),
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
