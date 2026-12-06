import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'backend_config.dart';

class _DmBackendException implements Exception {
  const _DmBackendException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PublicProfile {
  const PublicProfile({
    required this.uid,
    required this.displayName,
    required this.username,
    required this.sukaId,
    this.photoUrl,
    this.isOnline = false,
  });

  final String uid;
  final String displayName;
  final String username;
  final String sukaId;
  final String? photoUrl;
  final bool isOnline;

  factory PublicProfile.fromMap(Map<String, dynamic> map) {
    return PublicProfile(
      uid: map['uid'] as String,
      displayName: (map['displayName'] as String?) ?? 'BoAungDin user',
      username: (map['username'] as String?) ?? '',
      sukaId: (map['sukaId'] as String?) ?? '',
      photoUrl: map['photoUrl'] as String?,
      isOnline: map['isOnline'] ?? false,
    );
  }
}

class DmService {
  DmService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  String get currentUid {
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('အရင်ဆုံး အကောင့်ဝင်ပါ။');
    return uid;
  }

  // Username နဲ့ ရှာဖွေခြင်း
  Future<PublicProfile?> findByUsername(String input) async {
    final handle = input.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    if (!RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(handle)) {
      throw const FormatException('Username ကို မှန်ကန်စွာ ထည့်ပါ။');
    }

    final usernameDoc = await _firestore
        .collection('usernames')
        .doc(handle)
        .get();
    if (!usernameDoc.exists) return null;

    final uid = usernameDoc.data()?['uid'] as String?;
    if (uid == null || uid == currentUid) return null;

    return getPublicProfile(uid);
  }

  // Profile အချက်အလက် ရယူခြင်း
  Future<PublicProfile?> getPublicProfile(String uid) async {
    final doc = await _firestore.collection('publicProfiles').doc(uid).get();
    if (!doc.exists || doc.data() == null) return null;
    return PublicProfile.fromMap(doc.data()!);
  }

  // Chat အသစ်ဖွင့်ခြင်း သို့မဟုတ် ရှိပြီးသား Chat ကို ပြန်ရယူခြင်း
  Future<String> openOrCreateChat(String otherUid) async {
    final me = currentUid;
    if (otherUid == me)
      throw StateError('ကိုယ့်အကောင့်နဲ့ ကိုယ် chat မလုပ်နိုင်ပါ။');

    final response = await _backendRequest(
      '/api/chats/open',
      body: {'otherUid': otherUid},
    );
    final chatId = response['chatId'];
    if (chatId is! String || chatId.isEmpty) {
      throw const FormatException('Chat ID response မမှန်ကန်ပါ။');
    }
    return chatId;
  }

  Future<void> sendChatMessage(
    String chatId, {
    String text = '',
    String? mediaUrl,
    String? mediaType,
    String? replyToId,
    String? replyToText,
  }) async {
    if (text.trim().length > 4000) {
      throw const FormatException(
        'မက်ဆေ့ချ်ကို စာလုံး ၄၀၀၀ ထက်မရှည်စေပါနှင့်။',
      );
    }
    await _backendRequest(
      '/api/chats/${Uri.encodeComponent(chatId)}/messages',
      body: {
        'text': text,
        if (mediaUrl != null) 'mediaUrl': mediaUrl,
        if (mediaType != null) 'mediaType': mediaType,
        if (replyToId != null) 'replyToId': replyToId,
        if (replyToText != null) 'replyToText': replyToText,
      },
    );
  }

  Future<void> markMessagesSeen(String chatId, List<String> messageIds) async {
    if (messageIds.isEmpty) return;
    await _backendRequest(
      '/api/chats/${Uri.encodeComponent(chatId)}/seen',
      body: {'messageIds': messageIds},
    );
  }

  Future<String> createGroupChat({
    required String name,
    required List<String> memberIds,
  }) async {
    final cleanName = name.trim();
    final uniqueMemberIds = memberIds.toSet().toList()..remove(currentUid);
    if (cleanName.isEmpty || cleanName.length > 60) {
      throw const FormatException(
        'Group အမည်ကို စာလုံး ၁ မှ ၆၀ အတွင်း ထည့်ပါ။',
      );
    }
    if (uniqueMemberIds.isEmpty || uniqueMemberIds.length > 49) {
      throw const FormatException(
        'Group အတွက် မိတ်ဆွေ ၁ ယောက်မှ ၄၉ ယောက်အထိ ရွေးပါ။',
      );
    }

    final response = await _backendRequest(
      '/api/chats/group',
      body: {'name': cleanName, 'memberIds': uniqueMemberIds},
    );
    final chatId = response['chatId'];
    if (chatId is! String || chatId.isEmpty) {
      throw const FormatException('Group chat ID response မမှန်ကန်ပါ။');
    }
    return chatId;
  }

  Future<String> createCommunityGroup({
    required String name,
    String? bannerUrl,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty || cleanName.length > 60) {
      throw const FormatException(
        'Group အမည်ကို စာလုံး ၁ မှ ၆၀ အတွင်း ထည့်ပါ။',
      );
    }

    final response = await _backendRequest(
      '/api/groups/community',
      body: {
        'name': cleanName,
        if (bannerUrl != null && bannerUrl.isNotEmpty) 'bannerUrl': bannerUrl,
      },
    );
    final groupId = response['groupId'];
    if (groupId is! String || groupId.isEmpty) {
      throw const FormatException('Group ID response မမှန်ကန်ပါ။');
    }
    return groupId;
  }

  Future<bool> isChatBlocked(String chatId) async {
    final response = await _backendRequest(
      '/api/chats/${Uri.encodeComponent(chatId)}/status',
      method: 'GET',
    );
    final blocked = response['blocked'];
    if (blocked is! bool) {
      throw const FormatException('Chat status response မမှန်ကန်ပါ။');
    }
    return blocked;
  }

  Future<Map<String, dynamic>> _backendRequest(
    String path, {
    String method = 'POST',
    Map<String, dynamic>? body,
  }) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('အရင်ဆုံး အကောင့်ဝင်ပါ။');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('အကောင့်အတည်ပြုမရပါ။ ပြန်ဝင်ပြီး ထပ်ကြိုးစားပါ။');
    }

    final uri = Uri.parse(
      '${backendBaseUrl.replaceFirst(RegExp(r'/+$'), '')}$path',
    );
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };
    final response =
        await (method == 'GET'
                ? http.get(uri, headers: headers)
                : http.post(
                    uri,
                    headers: headers,
                    body: jsonEncode(body ?? const <String, dynamic>{}),
                  ))
            .timeout(const Duration(seconds: 30));
    final responseBody = response.body.trim();
    if (responseBody.isEmpty) {
      throw Exception('Backend response မရှိပါ။ HTTP ${response.statusCode}');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(responseBody);
    } on FormatException {
      throw _DmBackendException(
        response.statusCode == 404
            ? 'Render backend တွင် $path route မရှိပါ။ backend/server.js ကို deploy လုပ်ပါ။'
            : 'Backend response မမှန်ကန်ပါ။ HTTP ${response.statusCode}',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backend response မမှန်ကန်ပါ။');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['error']?.toString() ?? 'Request မအောင်မြင်ပါ။');
    }
    return decoded;
  }

  // မိမိပါဝင်သော Chat များကို စောင့်ကြည့်ခြင်း
  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> watchMyChats() {
    return _firestore
        .collection('chats')
        .where('participantIds', arrayContains: currentUid)
        .snapshots()
        .map((snapshot) {
          final docs = snapshot.docs.toList();
          // နောက်ဆုံးပို့ထားသော မက်ဆေ့ချ်အချိန်ဖြင့် အစဉ်လိုက် စီခြင်း
          docs.sort((a, b) {
            final aTime = a.data()['lastMessageAt'] as Timestamp?;
            final bTime = b.data()['lastMessageAt'] as Timestamp?;
            return (bTime?.millisecondsSinceEpoch ?? 0).compareTo(
              aTime?.millisecondsSinceEpoch ?? 0,
            );
          });
          return docs;
        });
  }

  // Chat တစ်ခုအတွင်း မက်ဆေ့ချ်များကို စောင့်ကြည့်ခြင်း
  Stream<QuerySnapshot<Map<String, dynamic>>> watchMessages(String chatId) {
    return _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots();
  }

  // မက်ဆေ့ချ် ပို့ခြင်း (စာသား)
  Future<void> sendMessage(String chatId, String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty) return;
    if (text.length > 4000) {
      throw const FormatException(
        'မက်ဆေ့ချ်ကို စာလုံး ၄၀၀၀ ထက်မရှည်စေပါနှင့်။',
      );
    }

    await sendChatMessage(chatId, text: text);
  }

  // မီဒီယာ (ပုံ/ဗီဒီယို) မက်ဆေ့ချ် ပို့ခြင်း
  // မီဒီယာ (ပုံ/ဗီဒီယို/အသံ) မက်ဆေ့ချ် ပို့ခြင်း
  Future<void> sendMediaMessage(
    String chatId,
    String mediaUrl,
    String mediaType,
  ) async {
    await sendChatMessage(chatId, mediaUrl: mediaUrl, mediaType: mediaType);
  }
}
