import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:orbit_chat/chat_screen.dart';
import 'package:video_player/video_player.dart'; // 👈 ဗီဒီယို အတွက် ထည့်ထားပါတယ်
import 'package:share_plus/share_plus.dart';

import 'auth_page.dart';
import 'dm_screens.dart';
import 'firebase_options.dart';
import 'admin_post_page.dart';
import 'profile_page.dart';
import 'app_theme.dart';
import 'app_language.dart';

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
  const InitializationSettings initializationSettings = InitializationSettings(
    android: initializationSettingsAndroid,
  );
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

  runApp(const BoAungDinApp());
}

class BoAungDinApp extends StatefulWidget {
  const BoAungDinApp({super.key});

  @override
  State<BoAungDinApp> createState() => _BoAungDinAppState();
}

class _BoAungDinAppState extends State<BoAungDinApp> {
  StreamSubscription<User?>? _authSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _themeSubscription;

  @override
  void initState() {
    super.initState();
    _authSubscription = FirebaseAuth.instance.authStateChanges().listen(
      _watchUserTheme,
    );
  }

  void _watchUserTheme(User? user) {
    _themeSubscription?.cancel();
    if (user == null) {
      appThemeMode.value = ThemeMode.dark;
      return;
    }

    _themeSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .snapshots()
        .listen(
          (snapshot) {
            appThemeMode.value = snapshot.data()?['themeMode'] == 'light'
                ? ThemeMode.light
                : ThemeMode.dark;
          },
          onError: (Object error) {
            debugPrint('Theme preference listener failed: $error');
          },
        );
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    _themeSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: appLocale,
      builder: (context, locale, _) => ValueListenableBuilder<ThemeMode>(
        valueListenable: appThemeMode,
        builder: (context, themeMode, _) => MaterialApp(
          title: 'BoAungDin',
          debugShowCheckedModeBanner: false,
          locale: locale,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en'), Locale('my')],
          themeMode: themeMode,
          theme: ThemeData(
            brightness: Brightness.light,
            useMaterial3: true,
            scaffoldBackgroundColor: const Color(0xFFF4F4F8),
            colorScheme: ColorScheme.fromSeed(
              seedColor: appYellow,
              brightness: Brightness.light,
            ),
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            useMaterial3: true,
            scaffoldBackgroundColor: const Color(0xFF0B0D17),
            colorScheme: ColorScheme.fromSeed(
              seedColor: appYellow,
              brightness: Brightness.dark,
            ),
          ),
          home: const AppEntry(),
        ),
      ),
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
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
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
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('Firebase Auth ချိတ်ဆက်မှုကို စစ်ဆေးပါ။')),
          );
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
  String _postKeyword = '';
  bool _showPostButton = true;

  Future<void> _openPostSearch() async {
    final controller = TextEditingController(text: _postKeyword);
    final keyword = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Theme.of(dialogContext).colorScheme.surface,
        title: Text(
          appText(context, 'Search posts', 'Post ရှာရန်'),
          style: TextStyle(
            color: Theme.of(dialogContext).colorScheme.onSurface,
          ),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(
            color: Theme.of(dialogContext).colorScheme.onSurface,
          ),
          decoration: InputDecoration(
            hintText: appText(
              context,
              'Enter a keyword',
              'Post Keyword ရိုက်ပါ',
            ),
            hintStyle: TextStyle(
              color: Theme.of(
                dialogContext,
              ).colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, ''),
            child: Text(appText(context, 'Clear', 'ရှင်းမည်')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: Text(appText(context, 'Search', 'ရှာမည်')),
          ),
        ],
      ),
    );
    if (!mounted || keyword == null) return;
    setState(() => _postKeyword = keyword);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.dispose();
    });
  }

  void _openProfile(String userId) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProfilePage(
          userId: userId,
          onSignOut: widget.onSignOut,
          postBuilder: (post, canManage) => AnnouncementPostCard(
            document: post,
            canManage: canManage,
            onSignOut: widget.onSignOut,
          ),
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  void _openDirectMessages() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const DmInboxPage()));
  }

  void _openNotifications() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _UserNotificationsPage(
          userId: user.uid,
          onSignOut: widget.onSignOut,
        ),
      ),
    );
  }

  void _openPostComposer() {
    if (FirebaseAuth.instance.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(
              context,
              'Sign in to create a post.',
              'Post တင်ရန် အရင်အကောင့်ဝင်ပါ။',
            ),
          ),
        ),
      );
      return;
    }

    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const AdminPostPage()));
  }

  Widget _buildMyAvatar() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const CircleAvatar(radius: 22, child: Text('S'));

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        final data = snapshot.data?.data() ?? <String, dynamic>{};
        final photoUrl = (data['photoUrl'] as String?) ?? user.photoURL;
        final name =
            (data['displayName'] as String?) ?? user.displayName ?? 'S';
        final initial = name.trim().isEmpty
            ? 'S'
            : String.fromCharCode(name.trim().runes.first).toUpperCase();
        return CircleAvatar(
          radius: 17,
          backgroundColor: const Color(0xFF29342D),
          backgroundImage: photoUrl == null || photoUrl.isEmpty
              ? null
              : NetworkImage(photoUrl),
          child: photoUrl == null || photoUrl.isEmpty
              ? Text(
                  initial,
                  style: const TextStyle(
                    color: appYellow,
                    fontWeight: FontWeight.bold,
                  ),
                )
              : null,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: NotificationListener<UserScrollNotification>(
          onNotification: (notification) {
            if (notification.depth != 0 ||
                notification.direction == ScrollDirection.idle) {
              return false;
            }
            final showButton =
                notification.direction == ScrollDirection.forward;
            if (_showPostButton != showButton) {
              setState(() => _showPostButton = showButton);
            }
            return false;
          },
          child: _buildChatsPage(),
        ),
      ),
      floatingActionButton: IgnorePointer(
        ignoring: !_showPostButton,
        child: AnimatedSlide(
          offset: _showPostButton ? Offset.zero : const Offset(0, 1.5),
          duration: const Duration(milliseconds: 180),
          child: AnimatedOpacity(
            opacity: _showPostButton ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: FloatingActionButton.small(
              onPressed: _openPostComposer,
              backgroundColor: appYellow,
              foregroundColor: Colors.black,
              tooltip: 'Post တင်ရန်',
              child: const Icon(Icons.add),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChatsPage() {
    final currentUid = FirebaseAuth.instance.currentUser!.uid;
    final colorScheme = Theme.of(context).colorScheme;

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          floating: false,
          elevation: 0,
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          surfaceTintColor: Colors.transparent,
          toolbarHeight: 68,
          automaticallyImplyLeading: false,
          titleSpacing: 20,
          title: Row(
            children: [
              IconButton.filledTonal(
                onPressed: _openPostSearch,
                tooltip: appText(context, 'Search posts', 'Post ရှာရန်'),
                icon: const Icon(Icons.search, size: 20),
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.surfaceContainerHighest,
                  foregroundColor: colorScheme.onSurface,
                  minimumSize: const Size(40, 40),
                  padding: const EdgeInsets.all(8),
                ),
              ),
              const Spacer(),
              const Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Bo',
                      style: TextStyle(
                        color: appYellow,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                    TextSpan(
                      text: 'Aung',
                      style: TextStyle(
                        color: appGreen,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                    TextSpan(
                      text: 'Din',
                      style: TextStyle(
                        color: appRed,
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('chats')
                    .where('participantIds', arrayContains: currentUid)
                    .snapshots(),
                builder: (context, snapshot) {
                  int unreadCount = 0;
                  if (snapshot.hasData) {
                    for (final doc in snapshot.data!.docs) {
                      final data = doc.data() as Map<String, dynamic>;
                      if (data['lastSenderId'] != null &&
                          data['lastSenderId'] != currentUid) {
                        unreadCount++;
                      }
                    }
                  }

                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Chat',
                        onPressed: _openDirectMessages,
                        icon: const Icon(Icons.forum_outlined, size: 20),
                        style: IconButton.styleFrom(
                          backgroundColor: colorScheme.surfaceContainerHighest,
                          foregroundColor: colorScheme.onSurface,
                          minimumSize: const Size(40, 40),
                          padding: const EdgeInsets.all(8),
                        ),
                      ),
                      if (unreadCount > 0)
                        Positioned(
                          right: 0,
                          top: 0,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: const BoxDecoration(
                              color: appRed,
                              shape: BoxShape.circle,
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 18,
                              minHeight: 18,
                            ),
                            child: Text(
                              '$unreadCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(width: 4),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('userNotifications')
                    .doc(currentUid)
                    .collection('items')
                    .where('read', isEqualTo: false)
                    .snapshots(),
                builder: (context, snapshot) {
                  final unreadCount = snapshot.data?.docs.length ?? 0;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Notifications',
                        onPressed: _openNotifications,
                        icon: const Icon(Icons.notifications_none, size: 20),
                        style: IconButton.styleFrom(
                          backgroundColor: colorScheme.surfaceContainerHighest,
                          foregroundColor: colorScheme.onSurface,
                          minimumSize: const Size(40, 40),
                          padding: const EdgeInsets.all(8),
                        ),
                      ),
                      if (unreadCount > 0)
                        Positioned(
                          right: 0,
                          top: 0,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(
                              minWidth: 18,
                              minHeight: 18,
                            ),
                            decoration: const BoxDecoration(
                              color: appRed,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              unreadCount > 99 ? '99+' : '$unreadCount',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: () {
                  final user = FirebaseAuth.instance.currentUser;
                  if (user != null) _openProfile(user.uid);
                },
                child: _buildMyAvatar(),
              ),
            ],
          ),
        ),

        SliverToBoxAdapter(
          child: StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance
                .collection('announcements')
                .orderBy('createdAt', descending: true)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      appText(
                        context,
                        'Could not load posts.',
                        'Post များကို ဖတ်မရပါ။',
                      ),
                      style: TextStyle(
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ),
                );
              }
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(color: appYellow),
                  ),
                );
              }

              final allAnnouncements = snapshot.data?.docs ?? [];
              final keyword = _postKeyword.toLowerCase();
              final announcements = keyword.isEmpty
                  ? allAnnouncements
                  : allAnnouncements.where((doc) {
                      try {
                        final data = doc.data();
                        if (data is! Map<String, dynamic>) return false;
                        final text = (data['text'] ?? '')
                            .toString()
                            .toLowerCase();
                        return text.contains(keyword);
                      } catch (_) {
                        return false;
                      }
                    }).toList();

              if (announcements.isEmpty) {
                return Center(
                  child: Text(
                    appText(context, 'No posts found.', 'Post မတွေ့ပါ။'),
                    style: TextStyle(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                );
              }

              return Padding(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (
                      var index = 0;
                      index < announcements.length;
                      index++
                    ) ...[
                      Builder(
                        builder: (context) {
                          final doc = announcements[index];
                          final uid = FirebaseAuth.instance.currentUser?.uid;
                          final data = doc.data() as Map<String, dynamic>;
                          final canManage =
                              uid != null && data['authorId'] == uid;
                          return AnnouncementPostCard(
                            document: doc,
                            canManage: canManage,
                            onSignOut: widget.onSignOut,
                          );
                        },
                      ),
                      if (index == 0 && announcements.length > 1)
                        const _MembersBetweenPosts(),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MembersBetweenPosts extends StatelessWidget {
  const _MembersBetweenPosts();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 2, 0, 3),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('publicProfiles')
            .orderBy('createdAt', descending: true)
            .limit(12)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Text(
              appText(
                context,
                'Could not load members.',
                'အသင်းဝင်များကို ဖတ်မရပါ။',
              ),
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            );
          }
          final profiles = snapshot.data?.docs ?? [];
          if (profiles.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      appText(
                        context,
                        'BoAungDin members',
                        'BoAungDin အကောင့်ဖွင့်ထားသူများ',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const _MemberDirectoryPage(),
                      ),
                    ),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(appText(context, 'See more', 'ဆက်ကြည့်ရန်')),
                  ),
                ],
              ),
              SizedBox(
                height: 82,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: profiles.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final profile = profiles[index].data();
                    final uid = (profile['uid'] ?? profiles[index].id)
                        .toString();
                    final name = (profile['displayName'] ?? 'BoAungDin')
                        .toString();
                    final photo = (profile['photoUrl'] ?? '').toString();
                    return SizedBox(
                      width: 58,
                      child: InkWell(
                        onTap: () => _openMemberProfile(context, uid),
                        borderRadius: BorderRadius.circular(12),
                        child: Column(
                          children: [
                            CircleAvatar(
                              radius: 23,
                              backgroundImage: photo.isEmpty
                                  ? null
                                  : NetworkImage(photo),
                              child: photo.isEmpty
                                  ? Text(
                                      name.isEmpty
                                          ? 'S'
                                          : name.characters.first.toUpperCase(),
                                    )
                                  : null,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              name,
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
            ],
          );
        },
      ),
    );
  }

  void _openMemberProfile(BuildContext context, String uid) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfilePage(
          userId: uid,
          postBuilder: (post, canManage) =>
              AnnouncementPostCard(document: post, canManage: canManage),
        ),
      ),
    );
  }
}

class _MemberDirectoryPage extends StatelessWidget {
  const _MemberDirectoryPage();

  @override
  Widget build(BuildContext context) {
    final profiles = FirebaseFirestore.instance
        .collection('publicProfiles')
        .orderBy('createdAt', descending: true)
        .snapshots();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          appText(
            context,
            'BoAungDin members',
            'BoAungDin အကောင့်ဖွင့်ထားသူများ',
          ),
        ),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: profiles,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Text(
                appText(
                  context,
                  'Could not load members.',
                  'အသင်းဝင်များကို ဖတ်မရပါ။',
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView.builder(
            itemCount: snapshot.data!.docs.length,
            itemBuilder: (context, index) {
              final doc = snapshot.data!.docs[index];
              final profile = doc.data();
              final name = (profile['displayName'] ?? 'BoAungDin').toString();
              final photo = (profile['photoUrl'] ?? '').toString();
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage: photo.isEmpty ? null : NetworkImage(photo),
                  child: photo.isEmpty
                      ? Text(
                          name.isEmpty
                              ? 'S'
                              : name.characters.first.toUpperCase(),
                        )
                      : null,
                ),
                title: Text(name),
                subtitle: profile['username'] == null
                    ? null
                    : Text('@${profile['username']}'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilePage(
                      userId: (profile['uid'] ?? doc.id).toString(),
                      postBuilder: (post, canManage) => AnnouncementPostCard(
                        document: post,
                        canManage: canManage,
                      ),
                    ),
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

// Post comments
class _AnnouncementCommentsSheet extends StatefulWidget {
  const _AnnouncementCommentsSheet({
    required this.postRef,
    required this.postAuthorId,
    required this.postId,
    required this.postText,
    this.onSignOut,
  });

  final DocumentReference postRef;
  final String? postAuthorId;
  final String postId;
  final String postText;
  final Future<void> Function()? onSignOut;

  @override
  State<_AnnouncementCommentsSheet> createState() =>
      _AnnouncementCommentsSheetState();
}

class _AnnouncementCommentsSheetState
    extends State<_AnnouncementCommentsSheet> {
  final _controller = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _sendComment() async {
    final text = _controller.text.trim();
    final user = FirebaseAuth.instance.currentUser;
    if (text.isEmpty || user == null || _sending) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _sending = true);
    try {
      final profile = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final profileData = profile.data() ?? {};
      final name =
          (profileData['displayName'] as String?) ??
          user.displayName ??
          'BoAungDin User';

      await widget.postRef.collection('comments').add({
        'text': text,
        'uid': user.uid,
        'authorName': name,
        'createdAt': FieldValue.serverTimestamp(),
      });
      await widget.postRef.update({'commentCount': FieldValue.increment(1)});
      if (mounted) _controller.clear();
      await _createPostNotification(
        messenger: messenger,
        recipientId: widget.postAuthorId,
        postId: widget.postId,
        postText: widget.postText,
        action: 'comment',
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.68,
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  appText(context, 'Comments', 'မှတ်ချက်များ'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                child: StreamBuilder<QuerySnapshot>(
                  stream: widget.postRef
                      .collection('comments')
                      .orderBy('createdAt', descending: true)
                      .snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Text(
                          appText(
                            context,
                            'Could not load comments.',
                            'Comment ဖတ်မရပါ',
                          ),
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      );
                    }
                    final docs = snapshot.data?.docs ?? [];
                    if (docs.isEmpty) {
                      return Center(
                        child: Text(
                          appText(
                            context,
                            'No comments yet.',
                            'Comment မရှိသေးပါ',
                          ),
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: docs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        final data = docs[index].data() as Map<String, dynamic>;
                        final commenterId = data['uid']?.toString();
                        final name =
                            (data['authorName'] as String?) ?? 'BoAungDin User';
                        final text = (data['text'] as String?) ?? '';
                        return StreamBuilder<
                          DocumentSnapshot<Map<String, dynamic>>
                        >(
                          stream: commenterId == null || commenterId.isEmpty
                              ? null
                              : FirebaseFirestore.instance
                                    .collection('publicProfiles')
                                    .doc(commenterId)
                                    .snapshots(),
                          builder: (context, profileSnapshot) {
                            final profile = profileSnapshot.data?.data() ?? {};
                            final displayName = (profile['displayName'] ?? name)
                                .toString();
                            final photoUrl = (profile['photoUrl'] ?? '')
                                .toString();
                            final initial = displayName.trim().isEmpty
                                ? 'S'
                                : String.fromCharCode(
                                    displayName.trim().runes.first,
                                  ).toUpperCase();
                            final isDark =
                                Theme.of(context).brightness == Brightness.dark;

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                InkWell(
                                  onTap:
                                      commenterId == null || commenterId.isEmpty
                                      ? null
                                      : () {
                                          Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) => ProfilePage(
                                                userId: commenterId,
                                                onSignOut: widget.onSignOut,
                                                postBuilder:
                                                    (post, canManage) =>
                                                        AnnouncementPostCard(
                                                          document: post,
                                                          canManage: canManage,
                                                          onSignOut:
                                                              widget.onSignOut,
                                                        ),
                                              ),
                                            ),
                                          );
                                        },
                                  borderRadius: BorderRadius.circular(24),
                                  child: CircleAvatar(
                                    radius: 19,
                                    backgroundColor: const Color(0xFF26362E),
                                    backgroundImage: photoUrl.isEmpty
                                        ? null
                                        : NetworkImage(photoUrl),
                                    child: photoUrl.isEmpty
                                        ? Text(
                                            initial,
                                            style: const TextStyle(
                                              color: appYellow,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF202A24)
                                          : const Color(0xFFECEAF5),
                                      borderRadius: const BorderRadius.only(
                                        topLeft: Radius.circular(4),
                                        topRight: Radius.circular(16),
                                        bottomLeft: Radius.circular(16),
                                        bottomRight: Radius.circular(16),
                                      ),
                                      border: Border.all(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary
                                            .withValues(alpha: 0.18),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          displayName,
                                          style: TextStyle(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          text,
                                          style: TextStyle(
                                            color: Theme.of(
                                              context,
                                            ).colorScheme.onSurface,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        maxLines: 3,
                        minLines: 1,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Comment ရေးပါ...',
                          hintStyle: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                          filled: true,
                          fillColor: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(
                              color: Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: 0.35),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(
                              color: Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: 0.25),
                            ),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        onSubmitted: (_) => _sendComment(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _sending ? null : _sendComment,
                      icon: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

DateTime? _postDateFromData(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  return null;
}

String _formatPostDate(DateTime date) {
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  final hour = date.hour.toString().padLeft(2, '0');
  final minute = date.minute.toString().padLeft(2, '0');
  return '$day/$month/${date.year} • $hour:$minute';
}

Future<void> _createPostNotification({
  required ScaffoldMessengerState? messenger,
  required String? recipientId,
  required String postId,
  required String postText,
  required String action,
}) async {
  final actor = FirebaseAuth.instance.currentUser;
  if (actor == null ||
      recipientId == null ||
      recipientId.isEmpty ||
      recipientId == actor.uid) {
    return;
  }

  try {
    final firestore = FirebaseFirestore.instance;
    final actorProfile = await firestore
        .collection('publicProfiles')
        .doc(actor.uid)
        .get();
    final profileData = actorProfile.data() ?? <String, dynamic>{};
    final actorName =
        (profileData['displayName'] as String?) ??
        actor.displayName ??
        'BoAungDin User';
    final actorPhotoUrl = (profileData['photoUrl'] as String?) ?? '';
    final trimmedPostText = postText.trim();

    await firestore
        .collection('userNotifications')
        .doc(recipientId)
        .collection('items')
        .add({
          'actorId': actor.uid,
          'actorName': actorName,
          'actorPhotoUrl': actorPhotoUrl,
          'action': action,
          'postId': postId,
          'postPreview': trimmedPostText.length > 120
              ? '${trimmedPostText.substring(0, 120)}...'
              : trimmedPostText,
          'read': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
  } catch (error) {
    if (messenger?.mounted == true) {
      messenger!.showSnackBar(SnackBar(content: Text('Noti ပို့မရပါ: $error')));
    }
  }
}

class AnnouncementPostCard extends StatefulWidget {
  const AnnouncementPostCard({
    super.key,
    required this.document,
    required this.canManage,
    this.onSignOut,
  });

  final DocumentSnapshot document;
  final bool canManage;
  final Future<void> Function()? onSignOut;

  @override
  State<AnnouncementPostCard> createState() => _AnnouncementPostCardState();
}

class _AnnouncementPostCardState extends State<AnnouncementPostCard> {
  static const _reactionEmojis = <String, String>{
    'like': '👍',
    'love': '❤️',
    'haha': '😂',
    'wow': '😮',
    'sad': '😢',
    'angry': '😡',
  };
  bool _showReactions = false;

  @override
  void initState() {
    super.initState();
    _recordPostView();
  }

  @override
  void didUpdateWidget(covariant AnnouncementPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document.id != widget.document.id) _recordPostView();
  }

  Future<void> _recordPostView() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final postRef = widget.document.reference;
    final viewRef = postRef.collection('views').doc(uid);
    try {
      await FirebaseFirestore.instance.runTransaction<void>((
        transaction,
      ) async {
        final viewSnapshot = await transaction.get(viewRef);
        if (viewSnapshot.exists) return;
        final postSnapshot = await transaction.get(postRef);
        if (!postSnapshot.exists) return;
        transaction.set(viewRef, {
          'uid': uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.update(postRef, {'viewCount': FieldValue.increment(1)});
      });
    } catch (error) {
      debugPrint('Post view count could not be saved: $error');
    }
  }

  List<String> _stringIds(dynamic value) {
    if (value is! Iterable) return <String>[];
    return value.whereType<String>().toSet().toList();
  }

  Future<bool> _addUniqueUserAction(
    String actionCollection,
    String countField,
  ) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;

    final ref = widget.document.reference;
    final actionRef = ref.collection(actionCollection).doc(uid);
    return FirebaseFirestore.instance.runTransaction<bool>((transaction) async {
      final actionSnapshot = await transaction.get(actionRef);
      if (actionSnapshot.exists) return false;
      final postSnapshot = await transaction.get(ref);
      if (!postSnapshot.exists) return false;
      transaction.set(actionRef, {
        'uid': uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      transaction.update(ref, {countField: FieldValue.increment(1)});
      return true;
    });
  }

  void _toggleReactionPicker() {
    setState(() => _showReactions = !_showReactions);
  }

  Future<void> _chooseReaction(String reaction) async {
    await _setReaction(reaction);
    if (mounted) setState(() => _showReactions = false);
  }

  Future<void> _setReaction(String reaction) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    final postData = widget.document.data() as Map<String, dynamic>;
    final postAuthorId = postData['authorId']?.toString();
    final postId = widget.document.id;
    final postText = (postData['text'] ?? '').toString();
    final ref = widget.document.reference;
    final reactionRef = ref.collection('reactions').doc(uid);
    final shouldNotify = await FirebaseFirestore.instance.runTransaction<bool>((
      transaction,
    ) async {
      final snapshot = await transaction.get(ref);
      final reactionSnapshot = await transaction.get(reactionRef);
      if (!snapshot.exists) return false;
      final data = snapshot.data() as Map<String, dynamic>? ?? {};
      final ids = _stringIds(data['likedBy']);
      final currentReaction =
          reactionSnapshot.data()?['type']?.toString() ??
          (ids.contains(uid) ? 'like' : null);

      if (currentReaction == reaction) {
        ids.remove(uid);
        transaction.update(ref, {'likedBy': ids, 'likeCount': ids.length});
        if (reactionSnapshot.exists) transaction.delete(reactionRef);
        return false;
      }

      if (!ids.contains(uid)) ids.add(uid);
      transaction.update(ref, {'likedBy': ids, 'likeCount': ids.length});
      transaction.set(reactionRef, {
        'uid': uid,
        'type': reaction,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      return true;
    });

    if (shouldNotify) {
      await _createPostNotification(
        messenger: messenger,
        recipientId: postAuthorId,
        postId: postId,
        postText: postText,
        action: 'like',
      );
    }
  }

  Future<void> _editPost(String currentText) async {
    final controller = TextEditingController(text: currentText);
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        var saving = false;
        String? error;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('Post ပြင်ရန်'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    maxLines: 8,
                    decoration: const InputDecoration(hintText: 'Post စာသား'),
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
                        final text = controller.text.trim();
                        if (text.isEmpty) {
                          setDialogState(
                            () => error = 'Post စာသား အလွတ် မထားပါနှင့်',
                          );
                          return;
                        }

                        setDialogState(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await widget.document.reference.update({
                            'text': text,
                            'editedAt': FieldValue.serverTimestamp(),
                            'updatedAt': FieldValue.serverTimestamp(),
                          });
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, true);
                          }
                        } catch (e) {
                          if (dialogContext.mounted) {
                            setDialogState(
                              () => error = 'ပြင်မရပါ: ${e.toString()}',
                            );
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
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('သိမ်းမည်'),
              ),
            ],
          ),
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.dispose();
    });
  }

  Future<void> _deletePost() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Post ဖျက်မလား'),
        content: const Text('Post နှင့် comment တွေကို ဖျက်ပါမည်။'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('မဖျက်တော့ပါ'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: appRed),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ဖျက်မည်'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final comments = await widget.document.reference
        .collection('comments')
        .get();
    final reactions = await widget.document.reference
        .collection('reactions')
        .get();
    final batch = FirebaseFirestore.instance.batch();
    for (final comment in comments.docs) {
      batch.delete(comment.reference);
    }
    for (final reaction in reactions.docs) {
      batch.delete(reaction.reference);
    }
    batch.delete(widget.document.reference);
    await batch.commit();
  }

  void _openComments() {
    final data = widget.document.data() as Map<String, dynamic>;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _AnnouncementCommentsSheet(
        postRef: widget.document.reference,
        postAuthorId: data['authorId']?.toString(),
        postId: widget.document.id,
        postText: (data['text'] ?? '').toString(),
        onSignOut: widget.onSignOut,
      ),
    );
  }

  Future<void> _sharePost(
    String text,
    String? mediaUrl,
    List<String> imageUrls,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final postData = widget.document.data() as Map<String, dynamic>;
    final postAuthorId = postData['authorId']?.toString();
    final postId = widget.document.id;
    final shareText = [
      if (text.isNotEmpty) text,
      if (imageUrls.isNotEmpty) ...imageUrls,
      if (imageUrls.isEmpty && mediaUrl != null && mediaUrl.isNotEmpty)
        mediaUrl,
      'BoAungDin',
    ].join('\n\n');

    final result = await SharePlus.instance.share(ShareParams(text: shareText));
    if (result.status == ShareResultStatus.success) {
      final newlyShared = await _addUniqueUserAction('shares', 'shareCount');
      if (newlyShared) {
        await _createPostNotification(
          messenger: messenger,
          recipientId: postAuthorId,
          postId: postId,
          postText: text,
          action: 'share',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foregroundColor = theme.colorScheme.onSurface;
    final data = widget.document.data() as Map<String, dynamic>;
    final text = (data['text'] ?? '').toString();
    final mediaUrl = data['imageUrl']?.toString();
    final mediaType = data['mediaType']?.toString();
    final storedImageUrls = data['imageUrls'];
    final imageUrls = storedImageUrls is Iterable
        ? storedImageUrls
              .whereType<String>()
              .where((url) => url.isNotEmpty)
              .toList()
        : <String>[];
    if (imageUrls.isEmpty &&
        mediaType == 'image' &&
        mediaUrl != null &&
        mediaUrl.isNotEmpty) {
      imageUrls.add(mediaUrl);
    }
    final createdAt = _postDateFromData(data['createdAt']);
    final updatedAt = _postDateFromData(data['updatedAt'] ?? data['editedAt']);
    final authorId = data['authorId']?.toString();
    final postTime = createdAt == null
        ? ''
        : updatedAt == null
        ? _formatPostDate(createdAt)
        : 'ပြင်ဆင် ${_formatPostDate(updatedAt)}';
    final likedBy = _stringIds(data['likedBy']);
    final shareCount = data['shareCount'] as int? ?? 0;
    final viewCount = data['viewCount'] as int? ?? 0;
    final videoViewCount = data['videoViewCount'] as int? ?? 0;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final liked = uid != null && likedBy.contains(uid);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (authorId != null && authorId.isNotEmpty)
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('publicProfiles')
                  .doc(authorId)
                  .snapshots(),
              builder: (context, profileSnapshot) {
                final profile = profileSnapshot.data?.data() ?? {};
                final authorName =
                    (profile['displayName'] ??
                            data['authorName'] ??
                            'BoAungDin User')
                        .toString();
                final username = (profile['username'] ?? '').toString();
                final photoUrl =
                    (profile['photoUrl'] ?? data['authorPhotoUrl'] ?? '')
                        .toString();
                final initial = authorName.trim().isEmpty
                    ? 'S'
                    : String.fromCharCode(
                        authorName.trim().runes.first,
                      ).toUpperCase();

                return Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 6, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ProfilePage(
                                  userId: authorId,
                                  onSignOut: widget.onSignOut,
                                  postBuilder: (post, canManage) =>
                                      AnnouncementPostCard(
                                        document: post,
                                        canManage: canManage,
                                        onSignOut: widget.onSignOut,
                                      ),
                                ),
                              ),
                            );
                          },
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 21,
                                  backgroundColor: const Color(0xFF26362E),
                                  backgroundImage: photoUrl.isEmpty
                                      ? null
                                      : NetworkImage(photoUrl),
                                  child: photoUrl.isEmpty
                                      ? Text(
                                          initial,
                                          style: const TextStyle(
                                            color: appYellow,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        )
                                      : null,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        authorName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ).copyWith(color: foregroundColor),
                                      ),
                                      Text(
                                        [
                                          if (username.isNotEmpty) '@$username',
                                          if (postTime.isNotEmpty) postTime,
                                        ].join('  ·  '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: foregroundColor.withValues(
                                            alpha: 0.6,
                                          ),
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (widget.canManage) ...[
                        IconButton(
                          tooltip: 'Edit post',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _editPost(text),
                          icon: Icon(
                            Icons.edit_outlined,
                            color: foregroundColor.withValues(alpha: 0.8),
                            size: 18,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete post',
                          visualDensity: VisualDensity.compact,
                          onPressed: _deletePost,
                          icon: const Icon(
                            Icons.delete_outline,
                            color: appRed,
                            size: 18,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          if ((authorId == null || authorId.isEmpty) &&
              (createdAt != null || widget.canManage))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  if (createdAt != null)
                    Expanded(
                      child: Text(
                        postTime,
                        style: TextStyle(
                          color: foregroundColor.withValues(alpha: 0.45),
                          fontSize: 11,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (widget.canManage) ...[
                    IconButton(
                      tooltip: 'Edit post',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _editPost(text),
                      icon: Icon(
                        Icons.edit_outlined,
                        color: foregroundColor.withValues(alpha: 0.8),
                        size: 20,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Delete post',
                      visualDensity: VisualDensity.compact,
                      onPressed: _deletePost,
                      icon: const Icon(
                        Icons.delete_outline,
                        color: appRed,
                        size: 20,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: _ExpandablePostText(text: text),
            ),
          if (mediaType == 'image' && imageUrls.isNotEmpty)
            imageUrls.length == 1
                ? GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            FullScreenImagePage(imageUrl: imageUrls.first),
                      ),
                    ),
                    child: Image.network(
                      imageUrls.first,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      loadingBuilder: (context, child, loadingProgress) {
                        if (loadingProgress == null) return child;
                        return const SizedBox(
                          height: 220,
                          child: Center(
                            child: CircularProgressIndicator(color: appYellow),
                          ),
                        );
                      },
                      errorBuilder: (_, _, _) => SizedBox(
                        height: 220,
                        child: Center(
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: foregroundColor.withValues(alpha: 0.6),
                            size: 48,
                          ),
                        ),
                      ),
                    ),
                  )
                : _PostImageGallery(imageUrls: imageUrls),
          if (mediaType == 'video' && mediaUrl != null)
            AnnouncementVideoPreview(
              videoUrl: mediaUrl,
              postReference: widget.document.reference,
            ),
          StreamBuilder<QuerySnapshot>(
            stream: widget.document.reference
                .collection('comments')
                .snapshots(),
            builder: (context, commentSnapshot) {
              final commenterIds = <String>{};
              for (final comment in commentSnapshot.data?.docs ?? []) {
                final commentData =
                    comment.data() as Map<String, dynamic>? ?? {};
                final commenterId = commentData['uid'];
                if (commenterId is String && commenterId.isNotEmpty) {
                  commenterIds.add(commenterId);
                }
              }
              final commentCount = commenterIds.isNotEmpty
                  ? commenterIds.length
                  : (data['commentCount'] as int? ?? 0);

              return Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                      stream: uid == null
                          ? null
                          : widget.document.reference
                                .collection('reactions')
                                .doc(uid)
                                .snapshots(),
                      builder: (context, reactionSnapshot) {
                        final reactionType = reactionSnapshot.data
                            ?.data()?['type']
                            ?.toString();
                        final emoji =
                            _reactionEmojis[reactionType] ??
                            (liked ? _reactionEmojis['like'] : null);
                        final activeReaction =
                            reactionType ?? (liked ? 'like' : null);
                        return Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.bottomLeft,
                          children: [
                            _ActionCountButton(
                              tooltip: 'React',
                              count: likedBy.length,
                              onPressed: _toggleReactionPicker,
                              icon: emoji == null
                                  ? Icon(
                                      Icons.favorite_border,
                                      color: foregroundColor.withValues(
                                        alpha: 0.8,
                                      ),
                                      size: 21,
                                    )
                                  : Text(
                                      emoji,
                                      style: const TextStyle(fontSize: 20),
                                    ),
                            ),
                            if (_showReactions)
                              Positioned(
                                left: 0,
                                bottom: 40,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme
                                        .colorScheme
                                        .surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: theme.colorScheme.outlineVariant,
                                    ),
                                  ),
                                  child: Wrap(
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 0,
                                    children: [
                                      ..._reactionEmojis.entries.map((entry) {
                                        final isSelected =
                                            activeReaction == entry.key;
                                        return Tooltip(
                                          message: entry.key,
                                          child: InkWell(
                                            onTap: () =>
                                                _chooseReaction(entry.key),
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                            child: AnimatedContainer(
                                              duration: const Duration(
                                                milliseconds: 120,
                                              ),
                                              padding: const EdgeInsets.all(2),
                                              decoration: BoxDecoration(
                                                color: isSelected
                                                    ? theme.colorScheme.primary
                                                          .withValues(
                                                            alpha: 0.2,
                                                          )
                                                    : Colors.transparent,
                                                shape: BoxShape.circle,
                                              ),
                                              child: Text(
                                                entry.value,
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }),
                                      if (liked)
                                        IconButton(
                                          tooltip: 'Unlike',
                                          visualDensity: VisualDensity.compact,
                                          constraints: const BoxConstraints(
                                            minWidth: 26,
                                            minHeight: 26,
                                          ),
                                          padding: EdgeInsets.zero,
                                          onPressed: () => _chooseReaction(
                                            activeReaction ?? 'like',
                                          ),
                                          icon: Icon(
                                            Icons.heart_broken_outlined,
                                            size: 16,
                                            color: theme.colorScheme.error,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    _ActionCountButton(
                      tooltip: 'Comment',
                      count: commentCount,
                      onPressed: _openComments,
                      icon: Icon(
                        Icons.mode_comment_outlined,
                        color: foregroundColor.withValues(alpha: 0.8),
                        size: 21,
                      ),
                    ),
                    _ActionCountButton(
                      tooltip: 'Share',
                      count: shareCount,
                      onPressed: () => _sharePost(text, mediaUrl, imageUrls),
                      icon: Icon(
                        Icons.share_outlined,
                        color: foregroundColor.withValues(alpha: 0.8),
                        size: 21,
                      ),
                    ),
                    _ActionCountButton(
                      tooltip: appText(context, 'Post views', 'ကြည့်ရှုမှု'),
                      count: viewCount,
                      onPressed: null,
                      icon: Icon(
                        Icons.visibility_outlined,
                        color: foregroundColor.withValues(alpha: 0.8),
                        size: 21,
                      ),
                    ),
                    if (mediaType == 'video')
                      _ActionCountButton(
                        tooltip: appText(
                          context,
                          'Video plays',
                          'ဗီဒီယိုဖွင့်မှု',
                        ),
                        count: videoViewCount,
                        onPressed: null,
                        icon: Icon(
                          Icons.play_circle_outline,
                          color: foregroundColor.withValues(alpha: 0.8),
                          size: 21,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _UserNotificationsPage extends StatelessWidget {
  const _UserNotificationsPage({required this.userId, this.onSignOut});

  final String userId;
  final Future<void> Function()? onSignOut;

  String _actionText(BuildContext context, String action) {
    if (action == 'like') {
      return appText(
        context,
        'liked your post.',
        'သင့် Post ကို Like လုပ်ခဲ့သည်။',
      );
    }
    if (action == 'comment') {
      return appText(
        context,
        'commented on your post.',
        'သင့် Post ကို Comment ရေးခဲ့သည်။',
      );
    }
    if (action == 'share') {
      return appText(
        context,
        'shared your post.',
        'သင့် Post ကို Share လုပ်ခဲ့သည်။',
      );
    }
    return appText(
      context,
      'interacted with your post.',
      'သင့် Post နှင့် အပြန်အလှန်လုပ်ဆောင်ခဲ့သည်။',
    );
  }

  Future<void> _openPost(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> notification,
  ) async {
    final data = notification.data();
    try {
      if (data['read'] != true) {
        await notification.reference.update({'read': true});
      }

      final postId = data['postId']?.toString() ?? '';
      if (postId.isEmpty) return;
      final post = await FirebaseFirestore.instance
          .collection('announcements')
          .doc(postId)
          .get();
      if (!context.mounted) return;
      if (!post.exists) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ဒီ Post ကို ဖျက်ထားပြီးပါပြီ။')),
        );
        return;
      }

      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              _NotificationPostPage(postId: postId, onSignOut: onSignOut),
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Notification ဖွင့်မရပါ: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foregroundColor = theme.colorScheme.onSurface;
    final notifications = FirebaseFirestore.instance
        .collection('userNotifications')
        .doc(userId)
        .collection('items')
        .orderBy('createdAt', descending: true)
        .limit(100);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        title: Text(appText(context, 'Notifications', 'အသိပေးချက်များ')),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: notifications.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Text(
                appText(
                  context,
                  'Could not load notifications.',
                  'Notification များကို ဖတ်မရပါ။',
                ),
                style: TextStyle(color: foregroundColor.withValues(alpha: 0.7)),
              ),
            );
          }
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: appYellow),
            );
          }

          final docs = snapshot.data?.docs ?? [];
          if (docs.isEmpty) {
            return Center(
              child: Text(
                appText(
                  context,
                  'No notifications yet.',
                  'Notification မရှိသေးပါ။',
                ),
                style: TextStyle(color: foregroundColor.withValues(alpha: 0.6)),
              ),
            );
          }

          return ListView.separated(
            itemCount: docs.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              color: foregroundColor.withValues(alpha: 0.1),
            ),
            itemBuilder: (context, index) {
              final notification = docs[index];
              final data = notification.data();
              final actorName = (data['actorName'] ?? 'BoAungDin User')
                  .toString();
              final photoUrl = (data['actorPhotoUrl'] ?? '').toString();
              final action = (data['action'] ?? '').toString();
              final preview = (data['postPreview'] ?? '').toString();
              final read = data['read'] == true;
              final createdAt = _postDateFromData(data['createdAt']);
              final initial = actorName.trim().isEmpty
                  ? 'S'
                  : String.fromCharCode(
                      actorName.trim().runes.first,
                    ).toUpperCase();

              return Material(
                color: read
                    ? Colors.transparent
                    : theme.colorScheme.primary.withValues(alpha: 0.12),
                child: ListTile(
                  dense: true,
                  visualDensity: const VisualDensity(vertical: -2),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 1,
                  ),
                  minVerticalPadding: 3,
                  onTap: () => _openPost(context, notification),
                  leading: CircleAvatar(
                    radius: 19,
                    backgroundColor: const Color(0xFF26362E),
                    backgroundImage: photoUrl.isEmpty
                        ? null
                        : NetworkImage(photoUrl),
                    child: photoUrl.isEmpty
                        ? Text(
                            initial,
                            style: TextStyle(
                              color: appYellow,
                              fontWeight: FontWeight.bold,
                            ),
                          )
                        : null,
                  ),
                  title: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: actorName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        TextSpan(text: ' ${_actionText(context, action)}'),
                      ],
                    ),
                    style: TextStyle(color: foregroundColor, fontSize: 13),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (preview.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            preview,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: foregroundColor.withValues(alpha: 0.65),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (createdAt != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            _formatPostDate(createdAt),
                            style: TextStyle(
                              color: foregroundColor.withValues(alpha: 0.45),
                              fontSize: 11,
                            ),
                          ),
                        ),
                    ],
                  ),
                  trailing: read
                      ? Icon(
                          Icons.chevron_right,
                          color: foregroundColor.withValues(alpha: 0.45),
                        )
                      : const Icon(Icons.circle, color: appYellow, size: 10),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _NotificationPostPage extends StatelessWidget {
  const _NotificationPostPage({required this.postId, this.onSignOut});

  final String postId;
  final Future<void> Function()? onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foregroundColor = theme.colorScheme.onSurface;
    final postReference = FirebaseFirestore.instance
        .collection('announcements')
        .doc(postId);
    final currentUid = FirebaseAuth.instance.currentUser?.uid;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        title: Text(appText(context, 'Post', 'ပို့စ်')),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: postReference.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Post ကိုဖွင့်မရပါ။',
                style: TextStyle(color: foregroundColor.withValues(alpha: 0.7)),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: appYellow),
            );
          }
          final post = snapshot.data!;
          if (!post.exists) {
            return Center(
              child: Text(
                'ဒီ Post ကို ဖျက်ထားပြီးပါပြီ။',
                style: TextStyle(color: foregroundColor.withValues(alpha: 0.7)),
              ),
            );
          }

          final authorId = post.data()?['authorId']?.toString();
          return SingleChildScrollView(
            padding: const EdgeInsets.only(top: 12),
            child: AnnouncementPostCard(
              document: post,
              canManage: currentUid != null && currentUid == authorId,
              onSignOut: onSignOut,
            ),
          );
        },
      ),
    );
  }
}

class _ActionCountButton extends StatelessWidget {
  const _ActionCountButton({
    required this.tooltip,
    required this.count,
    required this.icon,
    this.onPressed,
  });

  final String tooltip;
  final int count;
  final Widget icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.75),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpandablePostText extends StatefulWidget {
  const _ExpandablePostText({required this.text});
  final String text;

  @override
  State<_ExpandablePostText> createState() => _ExpandablePostTextState();
}

class _ExpandablePostTextState extends State<_ExpandablePostText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: widget.text,
            style: TextStyle(color: textColor, fontSize: 15),
          ),
          maxLines: 2,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: constraints.maxWidth);

        final needsExpansion = painter.didExceedMaxLines;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.text,
                style: TextStyle(color: textColor, fontSize: 15),
                maxLines: _expanded ? null : 2,
                overflow: _expanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
              if (needsExpansion)
                GestureDetector(
                  onTap: () => setState(() => _expanded = !_expanded),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      _expanded ? 'See less' : 'See more',
                      style: const TextStyle(
                        color: appGreen,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PostImageGallery extends StatefulWidget {
  const _PostImageGallery({required this.imageUrls});

  final List<String> imageUrls;

  @override
  State<_PostImageGallery> createState() => _PostImageGalleryState();
}

class _PostImageGalleryState extends State<_PostImageGallery> {
  int _currentPage = 0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 280,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            itemCount: widget.imageUrls.length,
            onPageChanged: (index) => setState(() => _currentPage = index),
            itemBuilder: (context, index) {
              final imageUrl = widget.imageUrls[index];
              return GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => FullScreenImagePage(imageUrl: imageUrl),
                  ),
                ),
                child: Image.network(
                  imageUrl,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return const Center(
                      child: CircularProgressIndicator(color: appYellow),
                    );
                  },
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.6),
                      size: 48,
                    ),
                  ),
                ),
              );
            },
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: Text(
                  '${_currentPage + 1}/${widget.imageUrls.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FullScreenImagePage extends StatelessWidget {
  const FullScreenImagePage({super.key, required this.imageUrl});
  final String imageUrl;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: InteractiveViewer(
        minScale: 0.8,
        maxScale: 5,
        panEnabled: true,
        child: Center(
          child: Image.network(
            imageUrl,
            width: double.infinity,
            height: double.infinity,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}

class AnnouncementVideoPreview extends StatefulWidget {
  const AnnouncementVideoPreview({
    super.key,
    required this.videoUrl,
    required this.postReference,
  });
  final String videoUrl;
  final DocumentReference postReference;

  @override
  State<AnnouncementVideoPreview> createState() =>
      _AnnouncementVideoPreviewState();
}

class _AnnouncementVideoPreviewState extends State<AnnouncementVideoPreview> {
  late final VideoPlayerController _controller;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl))
      ..setVolume(0)
      ..initialize()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((_) {});
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _openFullScreen() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerScreen(
          videoUrl: widget.videoUrl,
          postReference: widget.postReference,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: GestureDetector(
        onTap: _openFullScreen,
        child: AspectRatio(
          aspectRatio: _controller.value.isInitialized
              ? _controller.value.aspectRatio
              : 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(color: Colors.black),
              if (_controller.value.isInitialized)
                FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: _controller.value.size.width,
                    height: _controller.value.size.height,
                    child: VideoPlayer(_controller),
                  ),
                )
              else
                const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black38],
                  ),
                ),
              ),
              const Center(
                child: CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.play_arrow, color: Colors.white, size: 38),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==========================================
// ဗီဒီယို ကြည့်ဖို့ Screen အသစ်
// ==========================================
class VideoPlayerScreen extends StatefulWidget {
  final String videoUrl;
  final DocumentReference postReference;

  const VideoPlayerScreen({
    super.key,
    required this.videoUrl,
    required this.postReference,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late VideoPlayerController _controller;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl))
      ..initialize()
          .then((_) {
            if (mounted) {
              setState(() {});
              _controller.play();
              _recordVideoView();
            }
          })
          .catchError((_) {
            if (mounted) setState(() {});
          });
    _controller.addListener(_videoListener);
  }

  Future<void> _recordVideoView() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final viewRef = widget.postReference.collection('videoViews').doc(uid);
        final viewSnapshot = await transaction.get(viewRef);
        if (viewSnapshot.exists) return;
        final postSnapshot = await transaction.get(widget.postReference);
        if (!postSnapshot.exists) return;
        transaction.set(viewRef, {
          'uid': uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.update(widget.postReference, {
          'videoViewCount': FieldValue.increment(1),
        });
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Video ကြည့်ရှုမှု သိမ်းမရပါ: $error')),
        );
      }
    }
  }

  void _videoListener() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_videoListener);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Center(
        child: _controller.value.isInitialized
            ? LayoutBuilder(
                builder: (context, constraints) {
                  return SizedBox(
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    child: InteractiveViewer(
                      minScale: 1,
                      maxScale: 4,
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        fit: StackFit.expand,
                        children: [
                          FittedBox(
                            fit: BoxFit.contain,
                            child: SizedBox(
                              width: _controller.value.size.width,
                              height: _controller.value.size.height,
                              child: VideoPlayer(_controller),
                            ),
                          ),
                          _ControlsOverlay(controller: _controller),
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: 12,
                            child: VideoProgressIndicator(
                              _controller,
                              allowScrubbing: true,
                              colors: const VideoProgressColors(
                                playedColor: Colors.white,
                                bufferedColor: Colors.white38,
                                backgroundColor: Colors.white24,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              )
            : const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(color: Colors.white),
                  SizedBox(height: 12),
                  Text(
                    'ဗီဒီယို ဖွင့်နေသည်...',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ControlsOverlay extends StatelessWidget {
  const _ControlsOverlay({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        controller.value.isPlaying ? controller.pause() : controller.play();
      },
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          child: controller.value.isPlaying
              ? const SizedBox.shrink(key: ValueKey('playing'))
              : const CircleAvatar(
                  key: ValueKey('paused'),
                  radius: 34,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.play_arrow, color: Colors.white, size: 52),
                ),
        ),
      ),
    );
  }
}
