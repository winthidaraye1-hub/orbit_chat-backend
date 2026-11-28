import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:orbit_chat/chat_screen.dart';

import 'ai_chat_page.dart';
import 'auth_page.dart';
import 'dm_screens.dart';
import 'firebase_options.dart';

// ---------------------------------------------------------------------------
// Cloudinary ပြင်ဆင်မှုများ
// ---------------------------------------------------------------------------
const String cloudinaryCloudName = 'bz0rtmxx';
const String cloudinaryUploadPreset = 'sukachat_images';

// Background မှာ Notification ဝင်လာရင် လုပ်ဆောင်ရန် Function
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  print("နောက်ခံမှာ မက်ဆေ့ချ်ဝင်လာတယ်: ${message.messageId}");
}

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  FirebaseMessaging messaging = FirebaseMessaging.instance;
  await messaging.requestPermission(alert: true, badge: true, sound: true);

  const AndroidInitializationSettings initializationSettingsAndroid =
      AndroidInitializationSettings('@mipmap/ic_launcher');
  const InitializationSettings initializationSettings =
      InitializationSettings(android: initializationSettingsAndroid);
  await flutterLocalNotificationsPlugin.initialize(initializationSettings);

  FirebaseMessaging.onMessage.listen((RemoteMessage message) {
    RemoteNotification? notification = message.notification;
    AndroidNotification? android = message.notification?.android;

    if (notification != null && android != null) {
      flutterLocalNotificationsPlugin.show(
        notification.hashCode,
        notification.title,
        notification.body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'high_importance_channel',
            'High Importance Notifications',
            importance: Importance.max,
            priority: Priority.high,
          ),
        ),
      );
    }
  });

  runApp(const SukaChatApp());
}

class SukaChatApp extends StatelessWidget {
  const SukaChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SukaChat',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFF0B0D17),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF8B5CF6),
          brightness: Brightness.dark,
        ),
      ),
      home: const AppEntry(),
    );
  }
}

// ---------------------------------------------------------------------------
// Startup flow
// ---------------------------------------------------------------------------
class AppEntry extends StatefulWidget {
  const AppEntry({super.key});

  @override
  State<AppEntry> createState() => _AppEntryState();
}

class _AppEntryState extends State<AppEntry> with WidgetsBindingObserver {
  late final Future<User?> _initialAuth;
  bool? _signedIn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialAuth = FirebaseAuth.instance.authStateChanges().first;
    
    FirebaseAuth.instance.authStateChanges().listen((User? user) {
      if (user != null) {
        _saveFcmToken(user.uid);
        _updateOnlineStatus(user.uid, true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    if (state == AppLifecycleState.resumed) {
      _updateOnlineStatus(user.uid, true);
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _updateOnlineStatus(user.uid, false);
    }
  }

  Future<void> _updateOnlineStatus(String uid, bool isOnline) async {
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'isOnline': isOnline,
        'lastSeen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      print("❌ Online Status သိမ်းမရပါ: $e");
    }
  }

  Future<void> _saveFcmToken(String uid) async {
    try {
      String? token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        await FirebaseFirestore.instance.collection('users').doc(uid).set({
          'fcmToken': token,
        }, SetOptions(merge: true));
      }
    } catch (e) {
      print("Token မရပါ: $e");
    }
  }

  void _onLoginSuccess() {
    if (mounted) setState(() => _signedIn = true);
  }

  Future<void> _onSignOut() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await _updateOnlineStatus(user.uid, false);
    }
    await FirebaseAuth.instance.signOut();
    if (mounted) setState(() => _signedIn = false);
  }

  Widget _page(bool signedIn) {
    if (signedIn) {
      return HomePage(onSignOut: _onSignOut);
    }
    return AuthPage(onLoginSuccess: _onLoginSuccess);
  }

  @override
  Widget build(BuildContext context) {
    if (_signedIn != null) return _page(_signedIn!);

    return FutureBuilder<User?>(
      future: _initialAuth,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snapshot.hasError) {
          return const Scaffold(body: Center(child: Text('Firebase Auth ချိတ်ဆက်မှုကို စစ်ဆေးပါ။')));
        }
        return _page(snapshot.data != null);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Home Page
// ---------------------------------------------------------------------------
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.onSignOut});

  final Future<void> Function()? onSignOut;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  void _openSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SettingsScreen(onSignOut: widget.onSignOut)),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  void _openDirectMessages() {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DmInboxPage()));
  }

  Widget _buildMyAvatar() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const CircleAvatar(radius: 22, child: Text('S'));

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(user.uid).snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() ?? <String, dynamic>{};
        final photoUrl = (data['photoUrl'] as String?) ?? user.photoURL;
        final name = (data['displayName'] as String?) ?? user.displayName ?? 'S';
        final initial = name.trim().isEmpty ? 'S' : String.fromCharCode(name.trim().runes.first).toUpperCase();
        return CircleAvatar(
          radius: 22,
          backgroundColor: const Color(0xFF26213C),
          backgroundImage: photoUrl == null || photoUrl.isEmpty ? null : NetworkImage(photoUrl),
          child: photoUrl == null || photoUrl.isEmpty
              ? Text(initial, style: const TextStyle(color: Color(0xFFCCBFFF), fontWeight: FontWeight.bold))
              : null,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(child: _buildChatsPage()),
    );
  }

  Widget _buildChatsPage() {
    final currentUid = FirebaseAuth.instance.currentUser!.uid;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('SUKACHAT', style: TextStyle(color: Color(0xFFB7A1FF), letterSpacing: 3, fontSize: 12, fontWeight: FontWeight.bold)),
                      SizedBox(height: 6),
                      Text('Messages', style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
                StreamBuilder<QuerySnapshot>(
                  stream: FirebaseFirestore.instance.collection('chats').where('participantIds', arrayContains: currentUid).snapshots(),
                  builder: (context, snapshot) {
                    int unreadCount = 0;
                    if (snapshot.hasData) {
                      for (var doc in snapshot.data!.docs) {
                        final data = doc.data() as Map<String, dynamic>;
                        if (data['lastSenderId'] != null && data['lastSenderId'] != currentUid) {
                          unreadCount++;
                        }
                      }
                    }

                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'အကောင့်ချင်း စကားပြောရန်',
                          onPressed: _openDirectMessages,
                          icon: const Icon(Icons.forum_outlined),
                        ),
                        if (unreadCount > 0)
                          Positioned(
                            right: 0,
                            top: 0,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                              child: Text(
                                '$unreadCount',
                                style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(width: 4),
                
                GestureDetector(
                  onTap: _openSettings,
                  child: _buildMyAvatar(),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            child: TextField(
              readOnly: true,
              onTap: _openDirectMessages,
              decoration: InputDecoration(
                hintText: 'Search people and start a chat',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: const Color(0xFF151827),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
              ),
            ),
          ),
        ),
        
        SliverToBoxAdapter(
          child: SizedBox(
            height: 110,
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('users').where('isOnline', isEqualTo: true).snapshots(),
              builder: (context, snapshot) {
                if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
                
                final onlineUsers = snapshot.data!.docs.where((doc) => doc.id != currentUid).toList();
                if (onlineUsers.isEmpty) return const SizedBox.shrink();

                return ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: onlineUsers.length,
                  itemBuilder: (context, index) {
                    final userData = onlineUsers[index].data() as Map<String, dynamic>;
                    final name = userData['displayName'] ?? 'User';
                    final photoUrl = userData['photoUrl'];
                    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'S';

                    return Padding(
                      padding: const EdgeInsets.only(right: 18),
                      child: Column(
                        children: [
                          Stack(
                            children: [
                              CircleAvatar(
                                radius: 27,
                                backgroundColor: const Color(0xFF8B5CF6).withOpacity(0.2),
                                backgroundImage: photoUrl != null ? NetworkImage(photoUrl) : null,
                                child: photoUrl == null ? Text(initial, style: const TextStyle(color: Color(0xFF8B5CF6), fontWeight: FontWeight.bold)) : null,
                              ),
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF34D399),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: const Color(0xFF0B0D17), width: 2),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          Text(name.split(' ').first, style: const TextStyle(fontSize: 12, color: Colors.white)),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Row(
              children: [
                const Expanded(child: Text('Recent chats', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                TextButton(onPressed: _openDirectMessages, child: const Text('See all')),
              ],
            ),
          ),
        ),
        StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance.collection('chats').where('participantIds', arrayContains: currentUid).snapshots(),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const SliverToBoxAdapter(child: Center(child: CircularProgressIndicator()));
            }

            final chats = snapshot.data!.docs;
            if (chats.isEmpty) {
              return const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: Text('စကားဝိုင်း မရှိသေးပါ။', style: TextStyle(color: Colors.white54))),
                ),
              );
            }

            chats.sort((a, b) {
              final aTime = (a.data() as Map<String, dynamic>)['lastMessageAt'] as Timestamp?;
              final bTime = (b.data() as Map<String, dynamic>)['lastMessageAt'] as Timestamp?;
              return (bTime?.millisecondsSinceEpoch ?? 0).compareTo(aTime?.millisecondsSinceEpoch ?? 0);
            });

            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final chatData = chats[index].data() as Map<String, dynamic>;
                    final chatId = chats[index].id;
                    final participantIds = (chatData['participantIds'] as List<dynamic>).cast<String>();
                    final otherUid = participantIds.firstWhere((uid) => uid != currentUid);
                    final lastMessage = chatData['lastMessage'] ?? 'မက်ဆေ့ချ် မရှိပါ';
                    final lastMessageAt = chatData['lastMessageAt'] as Timestamp?;

                    String timeString = '';
                    if (lastMessageAt != null) {
                      final date = lastMessageAt.toDate();
                      timeString = '${date.hour % 12 == 0 ? 12 : date.hour % 12}:${date.minute.toString().padLeft(2, '0')} ${date.hour < 12 ? 'AM' : 'PM'}';
                    }

                    return FutureBuilder<DocumentSnapshot>(
                      future: FirebaseFirestore.instance.collection('publicProfiles').doc(otherUid).get(),
                      builder: (context, profileSnapshot) {
                        if (!profileSnapshot.hasData) return const SizedBox.shrink();
                        final profile = profileSnapshot.data!.data() as Map<String, dynamic>? ?? {};
                        final otherName = profile['displayName'] ?? 'SukaChat User';
                        final otherPhotoUrl = profile['photoUrl'] as String?;
                        final initial = otherName.isNotEmpty ? otherName[0].toUpperCase() : 'S';

                        return Card(
                          color: const Color(0xFF121522),
                          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                            leading: CircleAvatar(
                              radius: 25,
                              backgroundColor: const Color(0xFF8B5CF6).withOpacity(0.2),
                              backgroundImage: otherPhotoUrl != null && otherPhotoUrl.isNotEmpty ? NetworkImage(otherPhotoUrl) : null,
                              child: otherPhotoUrl == null || otherPhotoUrl.isEmpty
                                  ? Text(initial, style: const TextStyle(color: Color(0xFF8B5CF6), fontWeight: FontWeight.bold))
                                  : null,
                            ),
                            title: Text(otherName, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(lastMessage, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                            trailing: Text(timeString, style: const TextStyle(fontSize: 11)),
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ChatScreen(
                                    chatId: chatId,
                                    otherUid: otherUid,
                                    otherUserName: otherName,
                                    otherUserPhoto: otherPhotoUrl ?? '',
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    );
                  },
                  childCount: chats.length,
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

// ==========================================
// Settings Screen
// ==========================================
class SettingsScreen extends StatefulWidget {
  final Future<void> Function()? onSignOut;

  const SettingsScreen({super.key, this.onSignOut});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _uploadingAvatar = false;
  final TextEditingController _editNameController = TextEditingController();
  final TextEditingController _editUsernameController = TextEditingController();
  final TextEditingController _editBioController = TextEditingController(); // 👈 Bio အတွက် Controller အသစ်

  final String cloudinaryCloudName = 'bz0rtmxx';
  final String cloudinaryUploadPreset = 'sukachat_images';

  final Color colorYellow = const Color(0xFFFFC107);
  final Color colorGreen = const Color(0xFF34D399);
  final Color colorRed = const Color(0xFFFF5252);

  @override
  void dispose() {
    _editNameController.dispose();
    _editUsernameController.dispose();
    _editBioController.dispose();
    super.dispose();
  }

  void _showNotice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _pickAndUploadAvatar() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _uploadingAvatar) return;

    setState(() => _uploadingAvatar = true);
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 82, maxWidth: 1200, maxHeight: 1200);
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) throw const FormatException('ပုံဖိုင်အရွယ်အစားကို ၅ MB ထက်မကြီးစေပါနှင့်။');

      final mimeType = picked.mimeType ?? 'image/jpeg';
      if (!mimeType.startsWith('image/')) throw const FormatException('ဓာတ်ပုံဖိုင်ကိုသာ ရွေးချယ်ပါ။');

      final uri = Uri.parse('https://api.cloudinary.com/v1_1/$cloudinaryCloudName/upload');
      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = cloudinaryUploadPreset
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: 'avatar_${user.uid}_${DateTime.now().millisecondsSinceEpoch}'));

      final response = await request.send();
      final jsonMap = jsonDecode(await response.stream.bytesToString());

      if (response.statusCode != 200) throw Exception('တင်မှု မအောင်မြင်ပါ');

      final photoUrl = jsonMap['secure_url'] as String?;
      if (photoUrl == null || photoUrl.isEmpty) throw Exception('URL မရပါ');

      final firestore = FirebaseFirestore.instance;
      final batch = firestore.batch();
      batch.set(firestore.collection('users').doc(user.uid), {'photoUrl': photoUrl}, SetOptions(merge: true));
      batch.set(firestore.collection('publicProfiles').doc(user.uid), {'photoUrl': photoUrl}, SetOptions(merge: true));
      await batch.commit();

      try { await user.updatePhotoURL(photoUrl); } catch (_) {}

      _showNotice('Profile ပုံကို ပြောင်းပြီးပါပြီ။');
    } catch (e) {
      _showNotice('ပုံတင်မရပါ။ ထပ်မံကြိုးစားပါ။ ($e)');
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _saveProfileChanges({
    required String currentUsername, 
    required String displayName, 
    required String username,
    required String bio, // 👈 Bio ကို ထည့်မယ်
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('အကောင့်ဝင်ပါ။');

    final cleanName = displayName.trim();
    final cleanBio = bio.trim();
    final oldHandle = currentUsername.trim().toLowerCase();
    final newHandle = username.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();

    if (cleanName.isEmpty || cleanName.length > 40) throw const FormatException('အမည် မှားနေပါသည်။');
    if (!RegExp(r'^[a-zA-Z0-9_]{3,20}$').hasMatch(newHandle)) throw const FormatException('Username မှားနေပါသည်။');

    final firestore = FirebaseFirestore.instance;
    final uid = user.uid;
    final privateRef = firestore.collection('users').doc(uid);
    final publicRef = firestore.collection('publicProfiles').doc(uid);
    final newUsernameRef = firestore.collection('usernames').doc(newHandle);
    final oldUsernameRef = oldHandle.isEmpty || oldHandle == newHandle ? null : firestore.collection('usernames').doc(oldHandle);

    await firestore.runTransaction<void>((transaction) async {
      final newUsernameSnapshot = await transaction.get(newUsernameRef);
      final oldUsernameSnapshot = oldUsernameRef == null ? null : await transaction.get(oldUsernameRef);
      final privateSnapshot = await transaction.get(privateRef);

      if (newUsernameSnapshot.exists && newUsernameSnapshot.data()?['uid'] != uid) throw const FormatException('ဒီ username ကို သုံးပြီးသားပါ။');
      
      final now = Timestamp.now();
      if (!newUsernameSnapshot.exists) transaction.set(newUsernameRef, {'uid': uid, 'createdAt': now});
      if (oldUsernameRef != null && oldUsernameSnapshot!.exists) transaction.delete(oldUsernameRef);

      transaction.set(privateRef, {
        'displayName': cleanName,
        'username': newHandle,
        'bio': cleanBio, // 👈 Bio ကို သိမ်းမယ်
        'email': user.email,
        if (privateSnapshot.data()?['sukaId'] != null) 'sukaId': privateSnapshot.data()!['sukaId'],
      }, SetOptions(merge: true));
      transaction.set(publicRef, {
        'displayName': cleanName, 
        'username': newHandle,
        'bio': cleanBio, // 👈 Bio ကို public မှာလည်း သိမ်းမယ်
      }, SetOptions(merge: true));
    });

    try { await user.updateDisplayName(cleanName); } catch (_) {}
  }

  Future<void> _editProfile({required String currentName, required String currentUsername, required String currentBio}) async {
    _editNameController.text = currentName;
    _editUsernameController.text = currentUsername;
    _editBioController.text = currentBio;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        var saving = false;
        String? error;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('ပရိုဖိုင်ပြင်ဆင်ရန်'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: _editNameController, decoration: const InputDecoration(labelText: 'ပြသမည့်အမည်')),
                  const SizedBox(height: 10),
                  TextField(controller: _editUsernameController, decoration: const InputDecoration(labelText: 'Username')),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _editBioController, 
                    decoration: const InputDecoration(labelText: 'အကြောင်းအရာ (Bio)'),
                    maxLines: 2,
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: const TextStyle(color: Colors.red)),
                  ]
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(dialogContext, false), child: const Text('မပြင်တော့ပါ')),
              FilledButton(
                onPressed: saving ? null : () async {
                  setDialogState(() { saving = true; error = null; });
                  try {
                    await _saveProfileChanges(
                      currentUsername: currentUsername,
                      displayName: _editNameController.text,
                      username: _editUsernameController.text,
                      bio: _editBioController.text, // 👈 Bio ကို ပို့မယ်
                    );
                    if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                  } catch (e) {
                    if (dialogContext.mounted) setDialogState(() => error = e.toString());
                  } finally {
                    if (dialogContext.mounted) setDialogState(() => saving = false);
                  }
                },
                child: saving ? const CircularProgressIndicator() : const Text('သိမ်းမယ်'),
              ),
            ],
          ),
        );
      },
    );
    if (saved == true) _showNotice('ပရိုဖိုင်ကို ပြင်ဆင်ပြီးပါပြီ။');
  }

  Future<void> _sendPasswordReset() async {
    final email = FirebaseAuth.instance.currentUser?.email;
    if (email == null) return;
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      _showNotice('အီးမေးလ် ပို့ပြီးပါပြီ။');
    } catch (e) {
      _showNotice('ပို့မရပါ။ ($e)');
    }
  }

  Future<void> _resendVerification() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      await user.sendEmailVerification();
      _showNotice('အတည်ပြုရန် လင့်ခ် ပို့ပြီးပါပြီ။');
    } catch (e) {
      _showNotice('ပို့မရပါ။ ($e)');
    }
  }

  Future<void> _confirmSignOut() async {
    final shouldSignOut = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('အကောင့်မှ ထွက်မလား'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('မထွက်သေးပါ')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('ထွက်မယ်')),
        ],
      ),
    );
    if (shouldSignOut == true) {
      await widget.onSignOut?.call();
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const Scaffold(body: Center(child: Text('အကောင့်ဝင်ထားခြင်း မရှိပါ။')));

    return Scaffold(
      backgroundColor: const Color(0xFF0B0D17),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0D17),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('ဆက်တင်များ', style: TextStyle(color: Colors.white)),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('users').doc(user.uid).snapshots(),
        builder: (context, snapshot) {
          final profile = snapshot.data?.data() ?? {};
          final displayName = (profile['displayName'] as String?) ?? user.displayName ?? 'SukaChat User';
          final username = (profile['username'] as String?) ?? '';
          final bio = (profile['bio'] as String?) ?? 'အကြောင်းအရာ မရှိသေးပါ။'; // 👈 Bio ကို ယူမယ်
          final photoUrl = (profile['photoUrl'] as String?) ?? user.photoURL;
          final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'S';

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // 👇 Profile Card (အရွယ်အစား သေးသွားအောင် ပြင်ထားတယ်)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2C),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withOpacity(0.05)),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            CircleAvatar(
                              radius: 30, // 👈 ပုံအရွယ်အစား သေးသွားတယ်
                              backgroundColor: Colors.white10,
                              backgroundImage: photoUrl != null ? NetworkImage(photoUrl) : null,
                              child: photoUrl == null ? Text(initial, style: const TextStyle(fontSize: 24, color: Colors.white)) : null,
                            ),
                            Positioned(
                              bottom: -4,
                              right: 0,
                              child: GestureDetector(
                                onTap: _uploadingAvatar ? null : _pickAndUploadAvatar,
                                child: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: const BoxDecoration(color: Color(0xFFFFC107), shape: BoxShape.circle),
                                  child: _uploadingAvatar 
                                    ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                                    : const Icon(Icons.camera_alt, size: 14, color: Colors.black),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(displayName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                              Text(username.isEmpty ? 'Username မရှိပါ' : '@$username', style: const TextStyle(color: Colors.white54, fontSize: 13)),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => _editProfile(currentName: displayName, currentUsername: username, currentBio: bio),
                          icon: const Icon(Icons.edit, color: Color(0xFF34D399), size: 20),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // 👇 Suka ID နေရာမှာ Bio (အကြောင်းအရာ) ပြမယ်
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        bio,
                        style: const TextStyle(color: Colors.white70, fontSize: 13, fontStyle: FontStyle.italic),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              
              // 👇 အကွက်တွေကို သေးအောင် ပြင်ထားတယ်
              _buildTile(
                icon: Icons.email_outlined,
                title: 'အီးမေးလ်',
                subtitle: user.email ?? 'မရှိပါ',
                iconColor: user.emailVerified ? colorGreen : colorYellow,
                onTap: () => user.emailVerified ? _showNotice('အတည်ပြုပြီးပါပြီ။') : _resendVerification(),
              ),
              _buildTile(
                icon: Icons.lock_outline,
                title: 'စကားဝှက် ပြန်သတ်မှတ်ရန်',
                subtitle: 'အီးမေးလ်သို့ လင့်ခ်ပို့မည်',
                iconColor: colorGreen,
                onTap: _sendPasswordReset,
              ),
              
              // 👇 AI Agent အကွက်အသစ်
              _buildTile(
                icon: Icons.smart_toy_outlined,
                title: 'Suka AI Agent',
                subtitle: 'သင့်ကိုယ်စား အလိုအလျောက် ပြန်ဖြေရန်',
                iconColor: Colors.blueAccent,
                onTap: () {
                  // 👇 နှိပ်လိုက်ရင် AI Chat Page ကို ခေါ်သွားမယ်
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AiChatPage(),
                    ),
                  );
                },
              ),
              
              _buildTile(
                icon: Icons.info_outline,
                title: 'SukaChat အကြောင်း',
                subtitle: 'ဗားရှင်း ၁.၀',
                iconColor: colorYellow,
                onTap: () => showAboutDialog(context: context, applicationName: 'SukaChat', applicationVersion: '1.0'),
              ),

              const SizedBox(height: 20),
              
              // Logout Button
              SizedBox(
                height: 48, // 👈 ခလုတ်အရွယ်အစား သေးသွားတယ်
                child: OutlinedButton.icon(
                  onPressed: _confirmSignOut,
                  icon: Icon(Icons.logout, color: colorRed, size: 20),
                  label: Text('အကောင့်မှ ထွက်ရန်', style: TextStyle(color: colorRed, fontSize: 14)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: colorRed.withOpacity(0.5)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // 👇 Tile ဒီဇိုင်းကို သေးအောင် ပြင်ထားတယ်
  Widget _buildTile({required IconData icon, required String title, required String subtitle, required Color iconColor, required VoidCallback onTap}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2C),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        onTap: onTap,
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: iconColor.withOpacity(0.15), shape: BoxShape.circle),
          child: Icon(icon, color: iconColor, size: 18),
        ),
        title: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 12)),
        trailing: const Icon(Icons.chevron_right, color: Colors.white38, size: 18),
      ),
    );
  }
}