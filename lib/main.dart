import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import 'package:share_plus/share_plus.dart';

import 'auth_page.dart';
import 'dm_screens.dart';
import 'firebase_options.dart';
import 'admin_post_page.dart';
import 'profile_page.dart';
import 'app_theme.dart';
import 'app_language.dart';
import 'block_service.dart';
import 'friend_service.dart';
import 'group_screen_page.dart';
import 'backend_config.dart';

// 🔴 ဈေးဆိုင်အတွက် လိုအပ်သော ဖိုင်များ (သင့် lib ထဲမှာ ဒီအမည်တွေနဲ့ ဖိုင်ရှိဖို့ လိုပါတယ်)
// ရှိပြီးသား import ကို ဖျက်ပြီး ဒီလိုပြင်ရေးပါ
import 'shop_screen_page.dart' hide backendBaseUrl;
import 'add_product_screen.dart';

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
  HttpOverrides.global = MyHttpOverrides(); // 👈 ဒီလိုင်း ထည့်ပါ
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

HttpOverrides? MyHttpOverrides() {}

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
            scaffoldBackgroundColor: Colors.white,
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.black,
              brightness: Brightness.light,
            ).copyWith(error: const Color(0xFF424242)),
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            useMaterial3: true,
            scaffoldBackgroundColor: Colors.black,
            colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.white,
              brightness: Brightness.dark,
            ).copyWith(error: const Color(0xFFBDBDBD)),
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
  static const _postPageSize = 10;

  String _postKeyword = '';
  late Future<Set<String>> _blockedPeersFuture;
  final _feedScrollController = ScrollController();
  final Map<String, QueryDocumentSnapshot<Map<String, dynamic>>> _feedPosts =
      {};
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _firstPageSubscription;
  QueryDocumentSnapshot<Map<String, dynamic>>? _lastPostCursor;
  bool _firstPageInitialized = false;
  bool _loadingFirstPage = true;
  bool _loadingMorePosts = false;
  bool _hasMorePosts = true;
  bool _hasLoadedAdditionalPage = false;
  Object? _feedError;
  Object? _loadMoreError;

  @override
  void initState() {
    super.initState();
    _blockedPeersFuture = _loadBlockedPeers();
    _feedScrollController.addListener(_onFeedScroll);
    _subscribeToFirstPage();
  }

  @override
  void dispose() {
    _feedScrollController
      ..removeListener(_onFeedScroll)
      ..dispose();
    unawaited(_firstPageSubscription?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  void _subscribeToFirstPage() {
    unawaited(_firstPageSubscription?.cancel() ?? Future<void>.value());
    _firstPageSubscription = FirebaseFirestore.instance
        .collection('announcements')
        .orderBy('createdAt', descending: true)
        .limit(_postPageSize)
        .snapshots()
        .listen(
          (snapshot) {
            if (!mounted) return;
            final initializeCursor = !_firstPageInitialized;
            setState(() {
              for (final post in snapshot.docs) {
                _feedPosts[post.id] = post;
              }
              _feedError = null;
              if (initializeCursor) {
                _firstPageInitialized = true;
                _loadingFirstPage = false;
              }
              if (!_hasLoadedAdditionalPage) {
                _lastPostCursor = snapshot.docs.isEmpty
                    ? null
                    : snapshot.docs.last;
                _hasMorePosts = snapshot.docs.length == _postPageSize;
              } else if (snapshot.docs.length == _postPageSize) {
                _hasMorePosts = true;
              }
            });
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              if (_feedPosts.isEmpty) {
                _feedError = error;
                _loadingFirstPage = false;
              } else {
                _loadMoreError = error;
              }
            });
          },
        );
  }

  void _retryFirstPage() {
    setState(() {
      _feedError = null;
      _loadMoreError = null;
      if (_feedPosts.isEmpty) {
        _firstPageInitialized = false;
        _lastPostCursor = null;
        _hasLoadedAdditionalPage = false;
        _hasMorePosts = true;
        _loadingFirstPage = true;
      }
    });
    _subscribeToFirstPage();
  }

  void _onFeedScroll() {
    _maybeLoadMorePosts();
  }

  void _maybeLoadMorePosts() {
    if (!_feedScrollController.hasClients ||
        _loadingFirstPage ||
        _loadingMorePosts ||
        _loadMoreError != null ||
        !_hasMorePosts ||
        _lastPostCursor == null) {
      return;
    }
    if (_feedScrollController.position.extentAfter < 600) {
      unawaited(_loadMorePosts());
    }
  }

  Future<void> _loadMorePosts() async {
    final cursor = _lastPostCursor;
    if (_loadingMorePosts || !_hasMorePosts || cursor == null) return;

    setState(() {
      _loadingMorePosts = true;
      _loadMoreError = null;
    });
    try {
      final page = await FirebaseFirestore.instance
          .collection('announcements')
          .orderBy('createdAt', descending: true)
          .startAfterDocument(cursor)
          .limit(_postPageSize)
          .get();
      if (!mounted) return;
      setState(() {
        for (final post in page.docs) {
          _feedPosts[post.id] = post;
        }
        if (page.docs.isEmpty) {
          _hasMorePosts = false;
        } else {
          _hasLoadedAdditionalPage = true;
          _lastPostCursor = page.docs.last;
          _hasMorePosts = page.docs.length == _postPageSize;
        }
      });
    } catch (error) {
      if (mounted) setState(() => _loadMoreError = error);
    } finally {
      if (mounted) {
        setState(() => _loadingMorePosts = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _maybeLoadMorePosts();
        });
      }
    }
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _visiblePosts(
    Set<String> blockedPeers,
  ) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    final keyword = _postKeyword.toLowerCase();
    final posts = _feedPosts.values.where((post) {
      final data = post.data();
      final authorId = (data['authorId'] ?? '').toString();
      if (authorId.isNotEmpty &&
          authorId != currentUid &&
          blockedPeers.contains(authorId)) {
        return false;
      }
      if (keyword.isEmpty) return true;
      final title = (data['title'] ?? '').toString().toLowerCase();
      final text = (data['text'] ?? '').toString().toLowerCase();
      return title.contains(keyword) || text.contains(keyword);
    }).toList();
    posts.sort((first, second) {
      final firstDate =
          _postDateFromData(first.data()['createdAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final secondDate =
          _postDateFromData(second.data()['createdAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return secondDate.compareTo(firstDate);
    });
    return posts;
  }

  Widget _buildPostsSliver(Set<String> blockedPeers) {
    final theme = Theme.of(context);
    if (_feedError != null && _feedPosts.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                appText(
                  context,
                  'Could not load posts: $_feedError',
                  'Post များ ဖတ်မရပါ: $_feedError',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              TextButton(
                onPressed: _retryFirstPage,
                child: Text(appText(context, 'Retry', 'ပြန်စမ်းရန်')),
              ),
            ],
          ),
        ),
      );
    }
    if (_loadingFirstPage && _feedPosts.isEmpty) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(child: CircularProgressIndicator(color: appYellow)),
      );
    }

    final posts = _visiblePosts(blockedPeers);
    if (posts.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                appText(
                  context,
                  _hasMorePosts
                      ? 'No matches on this page.'
                      : 'No posts found.',
                  _hasMorePosts
                      ? 'ဒီစာမျက်နှာမှာ Post မတွေ့ပါ။'
                      : 'Post မတွေ့ပါ။',
                ),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              if (_loadMoreError != null)
                TextButton(
                  onPressed: _loadMorePosts,
                  child: Text(appText(context, 'Retry', 'ပြန်စမ်းရန်')),
                )
              else if (_hasMorePosts)
                TextButton(
                  onPressed: _loadMorePosts,
                  child: Text(
                    appText(context, 'Search more posts', 'နောက်ထပ်ရှာရန်'),
                  ),
                ),
              if (_loadingMorePosts)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(color: appYellow),
                ),
            ],
          ),
        ),
      );
    }

    final insertMembers = posts.length > 1;
    final hasFooter = _loadingMorePosts || _loadMoreError != null;
    final itemCount =
        posts.length + (insertMembers ? 1 : 0) + (hasFooter ? 1 : 0);
    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (insertMembers && index == 1) return const _MembersBetweenPosts();
        final postIndex = insertMembers && index > 1 ? index - 1 : index;
        if (postIndex < posts.length) {
          final post = posts[postIndex];
          final uid = FirebaseAuth.instance.currentUser?.uid;
          return AnnouncementPostCard(
            document: post,
            canManage: uid != null && post.data()['authorId'] == uid,
            onSignOut: widget.onSignOut,
            onDeleted: () {
              if (mounted) setState(() => _feedPosts.remove(post.id));
            },
          );
        }
        if (_loadMoreError != null) {
          return Center(
            child: TextButton(
              onPressed: _loadMorePosts,
              child: Text(
                appText(
                  context,
                  'Load more failed · Retry',
                  'မရပါ · ပြန်စမ်းရန်',
                ),
              ),
            ),
          );
        }
        return const Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator(color: appYellow)),
        );
      }, childCount: itemCount),
    );
  }

  Future<Set<String>> _loadBlockedPeers() async {
    try {
      return (await BlockService.load()).blockedPeers;
    } catch (error) {
      debugPrint(
        'Block settings could not be loaded; posts remain visible: $error',
      );
      return const <String>{};
    }
  }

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
        content: Row(
          children: [
            Expanded(
              child: TextField(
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
                onSubmitted: (value) =>
                    Navigator.pop(dialogContext, value.trim()),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: Text(appText(context, 'Search', 'ရှာပါ')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, ''),
            child: Text(appText(context, 'Clear', 'ရှင်းမည်')),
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
      if (mounted) {
        setState(() {
          _blockedPeersFuture = _loadBlockedPeers();
        });
      }
    });
  }

  void _openDirectMessages() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const DmInboxPage()));
  }

  void _openFriends() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const _MemberDirectoryPage()),
    );
  }

  void _openGroups() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const CommunityGroupScreenPage()),
    );
  }

  // 🔴 ဈေးဆိုင်စာမျက်နှာကို ဖွင့်ရန် Function အသစ်
  void _openShop() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const ShopScreenPage(),
      ),
    );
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

  Widget _buildNavigationIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 23),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
  }

  Widget _buildInboxNavigationIcon() {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('chats')
          .where('participantIds', arrayContains: uid)
          .snapshots(),
      builder: (context, snapshot) {
        var unreadCount = 0;
        for (final doc in snapshot.data?.docs ?? []) {
          final data = doc.data() as Map<String, dynamic>;
          if (data['lastSenderId'] != null && data['lastSenderId'] != uid) {
            unreadCount++;
          }
        }
        return _buildBadgedNavigationIcon(
          icon: Icons.forum_outlined,
          tooltip: appText(context, 'Inbox', 'စာပုံး'),
          onPressed: _openDirectMessages,
          badge: unreadCount == 0 ? null : '$unreadCount',
        );
      },
    );
  }

  Widget _buildProfileNavigationIcon() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return _buildNavigationIcon(
        icon: Icons.person_outline,
        tooltip: appText(context, 'Profile', 'ပရိုဖိုင်'),
        onPressed: () {},
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('publicProfiles')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        final photoUrl = (snapshot.data?.data()?['photoUrl'] ?? '').toString();
        return IconButton(
          onPressed: () => _openProfile(user.uid),
          tooltip: appText(context, 'Profile', 'ပရိုဖိုင်'),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
          icon: CircleAvatar(
            radius: 15,
            backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
            backgroundImage: photoUrl.isEmpty ? null : NetworkImage(photoUrl),
            child: photoUrl.isEmpty
                ? Icon(
                    Icons.person_outline,
                    size: 19,
                    color: Theme.of(context).colorScheme.onSurface,
                  )
                : null,
          ),
        );
      },
    );
  }

  Widget _buildNotificationNavigationIcon() {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('userNotifications')
          .doc(uid)
          .collection('items')
          .where('read', isEqualTo: false)
          .snapshots(),
      builder: (context, snapshot) {
        final unreadCount = snapshot.data?.docs.length ?? 0;
        return _buildBadgedNavigationIcon(
          icon: Icons.notifications_none,
          tooltip: appText(context, 'Notifications', 'အသိပေးချက်များ'),
          onPressed: _openNotifications,
          badge: unreadCount == 0
              ? null
              : unreadCount > 99
              ? '99+'
              : '$unreadCount',
        );
      },
    );
  }

  Widget _buildBadgedNavigationIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    required String? badge,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        _buildNavigationIcon(
          icon: icon,
          tooltip: tooltip,
          onPressed: onPressed,
        ),
        if (badge != null)
          Positioned(
            top: 3,
            right: 3,
            child: Container(
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              decoration: const BoxDecoration(
                color: appRed,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                badge,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(child: _buildChatsPage()),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
                width: 0.6,
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: _buildNavigationIcon(
                  icon: Icons.storefront_outlined,
                  tooltip: appText(context, 'Shop', 'ဈေးဝယ်ရန်'),
                  onPressed: _openShop,
                ),
              ),
              Expanded(
                child: _buildNavigationIcon(
                  icon: Icons.people_outline,
                  tooltip: appText(context, 'Friends', 'မိတ်ဆွေများ'),
                  onPressed: _openFriends,
                ),
              ),
              Expanded(
                child: _buildNavigationIcon(
                  icon: Icons.groups_outlined,
                  tooltip: appText(context, 'Groups', 'Group များ'),
                  onPressed: _openGroups,
                ),
              ),
              Expanded(
                child: Center(
                  child: IconButton.filled(
                    onPressed: _openPostComposer,
                    tooltip: appText(context, 'Create post', 'Post တင်ရန်'),
                    style: IconButton.styleFrom(
                      backgroundColor: appYellow,
                      foregroundColor: Colors.black,
                      minimumSize: const Size(48, 48),
                      maximumSize: const Size(48, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: const Icon(Icons.add_box_outlined, size: 25),
                  ),
                ),
              ),
              Expanded(child: _buildNotificationNavigationIcon()),
              Expanded(child: _buildInboxNavigationIcon()),
              Expanded(child: _buildProfileNavigationIcon()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChatsPage() {
    final colorScheme = Theme.of(context).colorScheme;

    return CustomScrollView(
      controller: _feedScrollController,
      slivers: [
        SliverAppBar(
          pinned: false,
          floating: true,
          snap: true,
          elevation: 0,
          backgroundColor: Colors.transparent,
          forceMaterialTransparency: true,
          scrolledUnderElevation: 0,
          shadowColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          toolbarHeight: 56,
          automaticallyImplyLeading: false,
          titleSpacing: 12,
          title: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.15,
                      shadows: [
                        Shadow(
                          color: colorScheme.shadow.withValues(alpha: 0.75),
                          offset: const Offset(1.5, 2),
                          blurRadius: 1.5,
                        ),
                        Shadow(
                          color: Colors.white.withValues(alpha: 0.55),
                          offset: const Offset(-0.8, -0.8),
                          blurRadius: 0.8,
                        ),
                      ],
                    ),
                    children: const [
                      TextSpan(
                        text: 'Bo',
                        style: TextStyle(color: appYellow),
                      ),
                      TextSpan(
                        text: 'Aung',
                        style: TextStyle(color: appGreen),
                      ),
                      TextSpan(
                        text: 'Din',
                        style: TextStyle(color: appRed),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
              IconButton(
                onPressed: _openPostSearch,
                tooltip: appText(context, 'Search posts', 'Post ရှာရန်'),
                icon: const Icon(Icons.search, size: 24),
                color: colorScheme.onSurface,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  foregroundColor: colorScheme.onSurface,
                  overlayColor: colorScheme.onSurface.withValues(alpha: 0.08),
                ),
              ),
            ],
          ),
        ),

        FutureBuilder<Set<String>>(
          future: _blockedPeersFuture,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        appText(
                          context,
                          'Could not load block settings.',
                          'Block စာရင်းကို ဖတ်မရပါ။',
                        ),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(
                            () => _blockedPeersFuture = _loadBlockedPeers(),
                          );
                        },
                        child: Text(appText(context, 'Retry', 'ပြန်စမ်းရန်')),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: CircularProgressIndicator(color: appYellow),
                ),
              );
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _maybeLoadMorePosts();
            });
            return _buildPostsSliver(snapshot.data!);
          },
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

class _MemberDirectoryPage extends StatefulWidget {
  const _MemberDirectoryPage();

  @override
  State<_MemberDirectoryPage> createState() => _MemberDirectoryPageState();
}

class _MemberDirectoryPageState extends State<_MemberDirectoryPage> {
  final _searchController = TextEditingController();
  final Map<String, Future<FriendStatus>> _friendStatusFutures = {};
  final Set<String> _friendActionsInProgress = {};
  String _searchQuery = '';
  bool _searching = false;

  Future<void> _performFriendAction(String userId, FriendStatus status) async {
    if (_friendActionsInProgress.contains(userId)) return;
    setState(() => _friendActionsInProgress.add(userId));
    try {
      switch (status) {
        case FriendStatus.none:
          await FriendService.sendRequest(userId);
          _friendStatusFutures[userId] = Future.value(FriendStatus.outgoing);
          break;
        case FriendStatus.incoming:
          await FriendService.respond(userId: userId, action: 'accept');
          _friendStatusFutures[userId] = Future.value(FriendStatus.friends);
          break;
        case FriendStatus.outgoing:
        case FriendStatus.friends:
        case FriendStatus.blocked:
          return;
      }
      if (mounted) setState(() {});
    } catch (error) {
      _friendStatusFutures.remove(userId);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                appText(
                  context,
                  'Friend request failed: $error',
                  'မိတ်ဆွေတောင်းဆိုမှု မအောင်မြင်ပါ။ $error',
                ),
              ),
            ),
          );
      }
    } finally {
      if (mounted) {
        setState(() => _friendActionsInProgress.remove(userId));
      }
    }
  }

  Widget _friendAction(String userId) {
    final future = _friendStatusFutures.putIfAbsent(
      userId,
      () => FriendService.getStatus(userId),
    );
    return FutureBuilder<FriendStatus>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return IconButton(
            tooltip: appText(
              context,
              'Retry friend status',
              'မိတ်ဆွေအခြေအနေ ပြန်စမ်းရန်',
            ),
            onPressed: () =>
                setState(() => _friendStatusFutures.remove(userId)),
            icon: const Icon(Icons.refresh),
          );
        }
        final status = snapshot.data;
        if (status == null) {
          return const SizedBox(
            width: 36,
            height: 36,
            child: Padding(
              padding: EdgeInsets.all(9),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }

        final busy = _friendActionsInProgress.contains(userId);
        final (label, icon, enabled) = switch (status) {
          FriendStatus.none => (
            appText(context, 'Add friend', 'မိတ်ဆွေဖွဲ့ရန်'),
            Icons.person_add_alt_1,
            true,
          ),
          FriendStatus.incoming => (
            appText(context, 'Accept', 'လက်ခံရန်'),
            Icons.person_add_alt,
            true,
          ),
          FriendStatus.outgoing => (
            appText(context, 'Requested', 'တောင်းဆိုထားသည်'),
            Icons.hourglass_top,
            false,
          ),
          FriendStatus.friends => (
            appText(context, 'Friends', 'မိတ်ဆွေဖြစ်ပြီး'),
            Icons.check,
            false,
          ),
          FriendStatus.blocked => (
            appText(context, 'Unavailable', 'အသုံးမပြုနိုင်ပါ'),
            Icons.block,
            false,
          ),
        };
        return OutlinedButton.icon(
          onPressed: enabled && !busy
              ? () => _performFriendAction(userId, status)
              : null,
          icon: busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(icon, size: 17),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profiles = FirebaseFirestore.instance
        .collection('publicProfiles')
        .orderBy('createdAt', descending: true)
        .snapshots();
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  hintText: appText(
                    context,
                    'Search members',
                    'မိတ်ဆွေများကို ရှာပါ',
                  ),
                  border: InputBorder.none,
                ),
                onChanged: (value) =>
                    setState(() => _searchQuery = value.trim().toLowerCase()),
              )
            : Text(
                appText(
                  context,
                  'BoAungDin members',
                  'BoAungDin အကောင့်ဖွင့်ထားသူများ',
                ),
              ),
        actions: [
          IconButton(
            tooltip: _searching
                ? appText(context, 'Close search', 'ရှာဖွေမှု ပိတ်ရန်')
                : appText(context, 'Search members', 'မိတ်ဆွေများကို ရှာရန်'),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                _searchQuery = '';
                _searchController.clear();
              });
            },
            icon: Icon(_searching ? Icons.close : Icons.search),
          ),
        ],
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
          final query = _searchQuery;
          final profiles = snapshot.data!.docs.where((doc) {
            if (query.isEmpty) return true;
            final profile = doc.data();
            final name = (profile['displayName'] ?? '')
                .toString()
                .toLowerCase();
            final username = (profile['username'] ?? '')
                .toString()
                .toLowerCase();
            return name.contains(query) || username.contains(query);
          }).toList();
          if (profiles.isEmpty) {
            return Center(
              child: Text(
                appText(context, 'No members found.', 'မိတ်ဆွေ မတွေ့ပါ။'),
              ),
            );
          }
          return ListView.builder(
            itemCount: profiles.length,
            itemBuilder: (context, index) {
              final doc = profiles[index];
              final profile = doc.data();
              final userId = (profile['uid'] ?? doc.id).toString();
              final name = (profile['displayName'] ?? 'BoAungDin').toString();
              final photo = (profile['photoUrl'] ?? '').toString();
              final isSelf = userId == FirebaseAuth.instance.currentUser?.uid;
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
                trailing: isSelf ? null : _friendAction(userId),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilePage(
                      userId: userId,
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
  String? _replyingToCommentId;
  String? _replyingToName;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _sendComment() async {
    final text = _controller.text.trim();
    final user = FirebaseAuth.instance.currentUser;
    if (text.isEmpty || _sending) return;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(
              context,
              'Sign in to comment.',
              'Comment ရေးရန် အကောင့်ဝင်ပါ။',
            ),
          ),
        ),
      );
      return;
    }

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

      if (_replyingToCommentId != null) {
        final commentRef = widget.postRef
            .collection('comments')
            .doc(_replyingToCommentId);
        await commentRef.collection('replies').add({
          'text': text,
          'uid': user.uid,
          'authorName': name,
          'createdAt': FieldValue.serverTimestamp(),
        });
        await commentRef.update({'replyCount': FieldValue.increment(1)});
      } else {
        await widget.postRef.collection('comments').add({
          'text': text,
          'uid': user.uid,
          'authorName': name,
          'createdAt': FieldValue.serverTimestamp(),
        });
        await widget.postRef.update({'commentCount': FieldValue.increment(1)});
      }
      if (mounted) _controller.clear();
      if (mounted) {
        setState(() {
          _replyingToCommentId = null;
          _replyingToName = null;
        });
      }
      await _createPostNotification(
        messenger: messenger,
        recipientId: widget.postAuthorId,
        postId: widget.postId,
        postText: widget.postText,
        action: 'comment',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(
                context,
                'Could not post comment: $error',
                'Comment ပို့မရပါ: $error',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _startReply(String commentId, String name) {
    setState(() {
      _replyingToCommentId = commentId;
      _replyingToName = name;
    });
  }

  Future<void> _toggleCommentLike(
    DocumentReference<Map<String, dynamic>> commentRef,
  ) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final reactionRef = commentRef.collection('reactions').doc(uid);

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      final commentSnapshot = await transaction.get(commentRef);
      final reactionSnapshot = await transaction.get(reactionRef);
      if (!commentSnapshot.exists) return;

      final data = commentSnapshot.data() ?? {};
      final likedBy = <String>{
        ...((data['likedBy'] as List<dynamic>? ?? const [])
            .whereType<String>()),
      };

      if (reactionSnapshot.exists || likedBy.contains(uid)) {
        likedBy.remove(uid);
        transaction.delete(reactionRef);
      } else {
        likedBy.add(uid);
        transaction.set(reactionRef, {
          'uid': uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      transaction.update(commentRef, {
        'likedBy': likedBy.toList(),
        'likeCount': likedBy.length,
      });
    });
  }

  String _commentAge(BuildContext context, dynamic value) {
    final createdAt = _postDateFromData(value);
    if (createdAt == null) return appText(context, 'now', 'ယခု');
    final age = DateTime.now().difference(createdAt);
    if (age.isNegative || age.inMinutes == 0) {
      return appText(context, 'now', 'ယခု');
    }
    if (age.inHours == 0) {
      return appText(context, '${age.inMinutes}m', '${age.inMinutes} မိနစ်');
    }
    if (age.inDays == 0) {
      return appText(context, '${age.inHours}h', '${age.inHours} နာရီ');
    }
    if (age.inDays < 7) {
      return appText(context, '${age.inDays}d', '${age.inDays} ရက်');
    }
    return '${createdAt.month}/${createdAt.day}/${createdAt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final requestedHeight = media.size.height * 0.82;
    final availableHeight = media.size.height - bottomInset - media.padding.top;
    final sheetHeight = requestedHeight < availableHeight
        ? requestedHeight
        : availableHeight;
    final theme = Theme.of(context);
    final user = FirebaseAuth.instance.currentUser;
    final userName = user?.displayName?.trim() ?? '';
    final userInitial = userName.isEmpty
        ? 'S'
        : String.fromCharCode(userName.runes.first).toUpperCase();

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SizedBox(
          height: sheetHeight,
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: widget.postRef
                .collection('comments')
                .orderBy('createdAt', descending: true)
                .snapshots(),
            builder: (context, snapshot) {
              final docs = snapshot.data?.docs ?? [];
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
                    child: Row(
                      children: [
                        const SizedBox(width: 40),
                        Expanded(
                          child: Center(
                            child: Text(
                              appText(
                                context,
                                'Comments (${docs.length})',
                                'မှတ်ချက်များ (${docs.length})',
                              ),
                              style: TextStyle(
                                color: theme.colorScheme.onSurface,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: appText(context, 'Close', 'ပိတ်ရန်'),
                          onPressed: () => Navigator.of(context).maybePop(),
                          icon: Icon(
                            Icons.close,
                            color: theme.colorScheme.onSurfaceVariant,
                            size: 21,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 0.6,
                    color: theme.colorScheme.outlineVariant,
                  ),
                  Expanded(
                    child: snapshot.hasError
                        ? Center(
                            child: Text(
                              appText(
                                context,
                                'Could not load comments.',
                                'Comment ဖတ်မရပါ',
                              ),
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        : docs.isEmpty
                        ? Center(
                            child: Text(
                              appText(
                                context,
                                'No comments yet.',
                                'Comment မရှိသေးပါ',
                              ),
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                            itemCount: docs.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 20),
                            itemBuilder: (context, index) {
                              final data = docs[index].data();
                              final commenterId = data['uid']?.toString();
                              final name =
                                  (data['authorName'] as String?) ??
                                  'BoAungDin User';
                              final text = (data['text'] as String?) ?? '';
                              final commentRef = docs[index].reference;
                              final age = _commentAge(
                                context,
                                data['createdAt'],
                              );
                              return StreamBuilder<
                                DocumentSnapshot<Map<String, dynamic>>
                              >(
                                stream:
                                    commenterId == null || commenterId.isEmpty
                                    ? null
                                    : FirebaseFirestore.instance
                                          .collection('publicProfiles')
                                          .doc(commenterId)
                                          .snapshots(),
                                builder: (context, profileSnapshot) {
                                  final profile =
                                      profileSnapshot.data?.data() ?? {};
                                  final displayName =
                                      (profile['displayName'] ?? name)
                                          .toString();
                                  final photoUrl = (profile['photoUrl'] ?? '')
                                      .toString();
                                  final initial = displayName.trim().isEmpty
                                      ? 'S'
                                      : String.fromCharCode(
                                          displayName.trim().runes.first,
                                        ).toUpperCase();
                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      InkWell(
                                        onTap:
                                            commenterId == null ||
                                                commenterId.isEmpty
                                            ? null
                                            : () {
                                                Navigator.of(context).push(
                                                  MaterialPageRoute<void>(
                                                    builder: (_) => ProfilePage(
                                                      userId: commenterId,
                                                      onSignOut:
                                                          widget.onSignOut,
                                                      postBuilder:
                                                          (post, canManage) =>
                                                              AnnouncementPostCard(
                                                                document: post,
                                                                canManage:
                                                                    canManage,
                                                                onSignOut: widget
                                                                    .onSignOut,
                                                              ),
                                                    ),
                                                  ),
                                                );
                                              },
                                        customBorder: const CircleBorder(),
                                        child: CircleAvatar(
                                          radius: 18,
                                          backgroundColor: theme
                                              .colorScheme
                                              .surfaceContainerHighest,
                                          backgroundImage: photoUrl.isEmpty
                                              ? null
                                              : NetworkImage(photoUrl),
                                          child: photoUrl.isEmpty
                                              ? Text(
                                                  initial,
                                                  style: TextStyle(
                                                    color: theme
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                )
                                              : null,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              text,
                                              style: TextStyle(
                                                color:
                                                    theme.colorScheme.onSurface,
                                                fontSize: 14,
                                                height: 1.35,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            StreamBuilder<
                                              DocumentSnapshot<
                                                Map<String, dynamic>
                                              >
                                            >(
                                              stream: commentRef
                                                  .collection('reactions')
                                                  .doc(
                                                    FirebaseAuth
                                                            .instance
                                                            .currentUser
                                                            ?.uid ??
                                                        '__signed_out__',
                                                  )
                                                  .snapshots(),
                                              builder: (context, likeSnapshot) {
                                                final liked =
                                                    likeSnapshot.data?.exists ==
                                                    true;
                                                final likeCount =
                                                    (data['likeCount']
                                                        as int?) ??
                                                    0;
                                                return Row(
                                                  children: [
                                                    Text(
                                                      age,
                                                      style: TextStyle(
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant
                                                            .withValues(
                                                              alpha: 0.8,
                                                            ),
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    InkWell(
                                                      onTap: () =>
                                                          _toggleCommentLike(
                                                            commentRef,
                                                          ),
                                                      child: Text(
                                                        appText(
                                                          context,
                                                          likeCount > 0
                                                              ? 'Like · $likeCount'
                                                              : 'Like',
                                                          likeCount > 0
                                                              ? 'Like · $likeCount'
                                                              : 'Like',
                                                        ),
                                                        style: TextStyle(
                                                          color: liked
                                                              ? theme
                                                                    .colorScheme
                                                                    .primary
                                                              : theme
                                                                    .colorScheme
                                                                    .onSurfaceVariant,
                                                          fontSize: 12,
                                                          fontWeight: liked
                                                              ? FontWeight.w700
                                                              : FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 12),
                                                    InkWell(
                                                      onTap: () => _startReply(
                                                        docs[index].id,
                                                        displayName,
                                                      ),
                                                      child: Text(
                                                        appText(
                                                          context,
                                                          'Reply',
                                                          'ပြန်စာ',
                                                        ),
                                                        style: TextStyle(
                                                          color: theme
                                                              .colorScheme
                                                              .onSurfaceVariant,
                                                          fontSize: 12,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                );
                                              },
                                            ),
                                            StreamBuilder<
                                              QuerySnapshot<
                                                Map<String, dynamic>
                                              >
                                            >(
                                              stream: commentRef
                                                  .collection('replies')
                                                  .orderBy('createdAt')
                                                  .snapshots(),
                                              builder: (context, replySnapshot) {
                                                final replies =
                                                    replySnapshot.data?.docs ??
                                                    [];
                                                if (replies.isEmpty) {
                                                  return const SizedBox.shrink();
                                                }
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        top: 10,
                                                      ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      for (final reply
                                                          in replies)
                                                        Builder(
                                                          builder: (context) {
                                                            final replyData =
                                                                reply.data();
                                                            final replyName =
                                                                (replyData['authorName']
                                                                    as String?) ??
                                                                'BoAungDin User';
                                                            final replyText =
                                                                (replyData['text']
                                                                    as String?) ??
                                                                '';
                                                            final replyAge =
                                                                _commentAge(
                                                                  context,
                                                                  replyData['createdAt'],
                                                                );
                                                            return Padding(
                                                              padding:
                                                                  const EdgeInsets.only(
                                                                    bottom: 8,
                                                                  ),
                                                              child: Row(
                                                                crossAxisAlignment:
                                                                    CrossAxisAlignment
                                                                        .start,
                                                                children: [
                                                                  CircleAvatar(
                                                                    radius: 12,
                                                                    backgroundColor: theme
                                                                        .colorScheme
                                                                        .surfaceContainerHighest,
                                                                    child: Text(
                                                                      replyName
                                                                              .trim()
                                                                              .isEmpty
                                                                          ? 'S'
                                                                          : replyName.trim()[0].toUpperCase(),
                                                                      style: TextStyle(
                                                                        color: theme
                                                                            .colorScheme
                                                                            .onSurfaceVariant,
                                                                        fontSize:
                                                                            9,
                                                                        fontWeight:
                                                                            FontWeight.w700,
                                                                      ),
                                                                    ),
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 8,
                                                                  ),
                                                                  Expanded(
                                                                    child: Column(
                                                                      crossAxisAlignment:
                                                                          CrossAxisAlignment
                                                                              .start,
                                                                      children: [
                                                                        Text(
                                                                          replyName,
                                                                          style: TextStyle(
                                                                            color:
                                                                                theme.colorScheme.onSurfaceVariant,
                                                                            fontSize:
                                                                                12,
                                                                            fontWeight:
                                                                                FontWeight.w700,
                                                                          ),
                                                                        ),
                                                                        const SizedBox(
                                                                          height:
                                                                              2,
                                                                        ),
                                                                        Text(
                                                                          replyText,
                                                                          style: TextStyle(
                                                                            color:
                                                                                theme.colorScheme.onSurface,
                                                                            fontSize:
                                                                                13,
                                                                          ),
                                                                        ),
                                                                        const SizedBox(
                                                                          height:
                                                                              3,
                                                                        ),
                                                                        Text(
                                                                          replyAge,
                                                                          style: TextStyle(
                                                                            color:
                                                                                theme.colorScheme.onSurfaceVariant,
                                                                            fontSize:
                                                                                11,
                                                                          ),
                                                                        ),
                                                                      ],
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
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              );
                            },
                          ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 0.6,
                    color: theme.colorScheme.outlineVariant,
                  ),
                  if (_replyingToName != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              appText(
                                context,
                                'Replying to $_replyingToName',
                                '$_replyingToName ကို ပြန်စာရေးနေသည်',
                              ),
                              style: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: appText(context, 'Cancel', 'ပယ်ဖျက်'),
                            onPressed: () {
                              setState(() {
                                _replyingToCommentId = null;
                                _replyingToName = null;
                              });
                            },
                            icon: Icon(
                              Icons.close,
                              size: 18,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor:
                              theme.colorScheme.surfaceContainerHighest,
                          backgroundImage: user?.photoURL == null
                              ? null
                              : NetworkImage(user!.photoURL!),
                          child: user?.photoURL == null
                              ? Text(
                                  userInitial,
                                  style: TextStyle(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                )
                              : null,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            minLines: 1,
                            maxLines: 4,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendComment(),
                            style: TextStyle(
                              color: theme.colorScheme.onSurface,
                              fontSize: 14,
                            ),
                            decoration: InputDecoration(
                              hintText: appText(
                                context,
                                _replyingToName == null
                                    ? 'Add a comment...'
                                    : 'Reply to $_replyingToName...',
                                _replyingToName == null
                                    ? 'မှတ်ချက်ရေးပါ...'
                                    : '$_replyingToName ကို ပြန်စာရေးပါ...',
                              ),
                              hintStyle: TextStyle(
                                color: theme.colorScheme.onSurfaceVariant,
                                fontSize: 14,
                              ),
                              filled: true,
                              fillColor:
                                  theme.colorScheme.surfaceContainerHighest,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                              suffixIcon: IconButton(
                                tooltip: appText(
                                  context,
                                  'Post comment',
                                  'Comment ပို့ရန်',
                                ),
                                onPressed: _sending ? null : _sendComment,
                                icon: _sending
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Icon(
                                        Icons.send_rounded,
                                        color: theme.colorScheme.onSurface,
                                        size: 20,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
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
    this.onDeleted,
  });

  final DocumentSnapshot document;
  final bool canManage;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onDeleted;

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
  bool _reactionSaving = false;
  bool _showReactionTray = false;
  bool _deletingPost = false;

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

  void _toggleReactionTray() {
    if (_reactionSaving) return;
    setState(() => _showReactionTray = !_showReactionTray);
  }

  Widget _buildReactionTray() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
            child: Wrap(
              spacing: 2,
              children: [
                for (final entry in _reactionEmojis.entries)
                  Tooltip(
                    message: entry.key,
                    child: InkWell(
                      onTap: _reactionSaving
                          ? null
                          : () {
                              setState(() => _showReactionTray = false);
                              unawaited(_chooseReaction(entry.key));
                            },
                      borderRadius: BorderRadius.circular(20),
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: Center(
                          child: Text(
                            entry.value,
                            style: const TextStyle(fontSize: 18),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _chooseReaction(String reaction) async {
    if (_reactionSaving) return;
    setState(() => _reactionSaving = true);
    try {
      await _setReaction(reaction);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                appText(
                  context,
                  'Could not save your reaction: $error',
                  'Reaction သိမ်းမရပါ: $error',
                ),
              ),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _reactionSaving = false);
    }
  }

  Future<void> _setReaction(String reaction) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('အရင်ဆုံး အကောင့်ဝင်ပါ။');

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
    if (_deletingPost) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Post ဖျက်မလား'),
        content: Text(
          appText(
            context,
            'This post, its comments, and reactions will be deleted.',
            'Post, comment နှင့် reaction များကို ဖျက်ပါမည်။',
          ),
        ),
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

    setState(() => _deletingPost = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('အရင်ဆုံး အကောင့်ဝင်ပါ။');
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw StateError('အကောင့်အတည်ပြုမရပါ။ ပြန်ဝင်ပြီး ထပ်ကြိုးစားပါ။');
      }

      final baseUrl = backendBaseUrl.replaceFirst(RegExp(r'/+$'), '');
      final uri = Uri.parse(
        '$baseUrl/api/posts/${Uri.encodeComponent(widget.document.id)}/delete',
      );
      final response = await http
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 45));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        var message = 'HTTP ${response.statusCode}';
        final body = response.body.trim();
        if (body.isNotEmpty) {
          try {
            final decoded = jsonDecode(body);
            message = decoded is Map<String, dynamic>
                ? (decoded['error']?.toString() ?? message)
                : body;
          } on FormatException {
            message = body;
          }
        }
        throw Exception(message);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(context, 'Post deleted.', 'Post ဖျက်ပြီးပါပြီ။'),
          ),
        ),
      );
      widget.onDeleted?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                appText(
                  context,
                  'Could not delete post: $error',
                  'Post ဖျက်မရပါ။ $error',
                ),
              ),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _deletingPost = false);
    }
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
    final title = (data['title'] ?? '').toString();
    final text = (data['text'] ?? '').toString();
    final titleColorName = postTextColorName(data['titleColor']);
    final postTitleColor = titleColorName == null
        ? foregroundColor
        : postComposerTextColorFor(titleColorName, theme.brightness);
    final textColorName = postTextColorName(data['textColor']);
    final postTextColor = textColorName == null
        ? foregroundColor
        : postComposerTextColorFor(textColorName, theme.brightness);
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
        color: theme.scaffoldBackgroundColor,
        borderRadius: BorderRadius.zero,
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
                                  backgroundColor: const Color(0xFF262626),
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
                          onPressed: _deletingPost ? null : _deletePost,
                          icon: _deletingPost
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: appRed,
                                  ),
                                )
                              : const Icon(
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
                      onPressed: _deletingPost ? null : _deletePost,
                      icon: _deletingPost
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: appRed,
                              ),
                            )
                          : const Icon(
                              Icons.delete_outline,
                              color: appRed,
                              size: 20,
                            ),
                    ),
                  ],
                ],
              ),
            ),
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                title,
                style: TextStyle(
                  color: postTitleColor,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: _ExpandablePostText(text: text, color: postTextColor),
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

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: _showReactionTray
                        ? _buildReactionTray()
                        : const SizedBox.shrink(),
                  ),
                  Padding(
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
                            return _ActionCountButton(
                              tooltip: appText(context, 'Like', 'Like ပေးရန်'),
                              count: likedBy.length,
                              onPressed: _reactionSaving
                                  ? null
                                  : _toggleReactionTray,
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
                          onPressed: () =>
                              _sharePost(text, mediaUrl, imageUrls),
                          icon: Icon(
                            Icons.share_outlined,
                            color: foregroundColor.withValues(alpha: 0.8),
                            size: 21,
                          ),
                        ),
                        _ActionCountButton(
                          tooltip: appText(
                            context,
                            'Post views',
                            'ကြည့်ရှုမှု',
                          ),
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
                  ),
                ],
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
                    backgroundColor: const Color(0xFF262626),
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
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(width: 3),
              Text(
                '$count',
                style: TextStyle(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.75),
                  fontSize: 10,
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
  const _ExpandablePostText({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  State<_ExpandablePostText> createState() => _ExpandablePostTextState();
}

class _ExpandablePostTextState extends State<_ExpandablePostText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.color;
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
      body: Center(
        child: InteractiveViewer(
          child: Image.network(
            imageUrl,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(
              Icons.broken_image_outlined,
              color: Colors.white,
              size: 48,
            ),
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
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _isPlaying = false;
  bool _hasTrackedView = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl))
      ..initialize().then((_) {
        if (mounted) setState(() => _isInitialized = true);
      });
    _controller.addListener(_onPlaybackUpdate);
  }

  void _onPlaybackUpdate() {
    if (!mounted) return;
    final isPlaying = _controller.value.isPlaying;
    if (isPlaying != _isPlaying) {
      setState(() => _isPlaying = isPlaying);
    }
    if (isPlaying && !_hasTrackedView) {
      _hasTrackedView = true;
      _trackVideoView();
    }
  }

  Future<void> _trackVideoView() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final viewRef = widget.postReference
        .collection('videoViews')
        .doc(uid);
    try {
      await FirebaseFirestore.instance.runTransaction<void>((
        transaction,
      ) async {
        final viewSnapshot = await transaction.get(viewRef);
        if (viewSnapshot.exists) return;
        transaction.set(viewRef, {
          'uid': uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.update(widget.postReference, {
          'videoViewCount': FieldValue.increment(1),
        });
      });
    } catch (error) {
      debugPrint('Video view count could not be saved: $error');
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onPlaybackUpdate);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: _isInitialized
          ? Stack(
              alignment: Alignment.center,
              children: [
                VideoPlayer(_controller),
                if (!_isPlaying)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: () {
                        _controller.play();
                        setState(() {});
                      },
                      child: Container(
                        color: Colors.black26,
                        child: const Center(
                          child: Icon(
                            Icons.play_circle_fill,
                            size: 64,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_isPlaying)
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: IconButton(
                      icon: const Icon(
                        Icons.pause_circle_filled,
                        color: Colors.white,
                        size: 36,
                      ),
                      onPressed: () {
                        _controller.pause();
                        setState(() {});
                      },
                    ),
                  ),
              ],
            )
          : const Center(child: CircularProgressIndicator()),
    );
  }
}