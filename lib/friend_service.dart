import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'backend_config.dart';

enum FriendStatus { none, outgoing, incoming, friends, blocked }

class FriendOverview {
  const FriendOverview({required this.friends, required this.incoming});

  final List<String> friends;
  final List<String> incoming;

  factory FriendOverview.fromJson(Map<String, dynamic> json) {
    final friends = json['friends'];
    final incoming = json['incoming'];
    if (friends is! List || incoming is! List) {
      throw const FormatException('မိတ်ဆွေစာရင်း response မမှန်ကန်ပါ။');
    }
    return FriendOverview(
      friends: friends.whereType<String>().toList(),
      incoming: incoming.whereType<String>().toList(),
    );
  }
}

class FriendService {
  static const _timeout = Duration(seconds: 30);

  static Future<FriendOverview> loadFriends(String userId) async {
    try {
      final json = await _request(
        'GET',
        '/api/friends',
        queryParameters: {'userId': userId},
      );
      return FriendOverview.fromJson(json);
    } catch (_) {
      final firestore = FirebaseFirestore.instance;
      final friendships = await firestore
          .collection('friendships')
          .where('memberIds', arrayContains: userId)
          .limit(100)
          .get();
      final friends = friendships.docs
          .expand(
            (doc) => (doc.data()['memberIds'] as List<dynamic>? ?? const []),
          )
          .whereType<String>()
          .where((memberId) => memberId != userId)
          .toSet()
          .toList();

      final user = FirebaseAuth.instance.currentUser;
      final incoming = <String>[];
      if (user != null && user.uid == userId) {
        final requests = await firestore
            .collection('friendRequests')
            .where('recipientId', isEqualTo: userId)
            .limit(100)
            .get();
        incoming.addAll(
          requests.docs
              .map((doc) => doc.data()['requesterId']?.toString())
              .whereType<String>(),
        );
      }
      return FriendOverview(friends: friends, incoming: incoming);
    }
  }

  static Future<FriendStatus> getStatus(String userId) async {
    try {
      final json = await _request(
        'GET',
        '/api/friends/status',
        queryParameters: {'userId': userId},
      );
      return switch (json['status']) {
        'none' => FriendStatus.none,
        'outgoing' => FriendStatus.outgoing,
        'incoming' => FriendStatus.incoming,
        'friends' => FriendStatus.friends,
        'blocked' => FriendStatus.blocked,
        _ => throw const FormatException('Friend status response မမှန်ကန်ပါ။'),
      };
    } catch (_) {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) rethrow;

      final pairId = _pairId(user.uid, userId);
      final firestore = FirebaseFirestore.instance;
      final statusDocs = await Future.wait([
        firestore.collection('friendships').doc(pairId).get(),
        firestore.collection('friendRequests').doc(pairId).get(),
        firestore
            .collection('userBlocks')
            .doc(_blockId(user.uid, userId))
            .get(),
        firestore
            .collection('userBlocks')
            .doc(_blockId(userId, user.uid))
            .get(),
      ]);
      final friendship = statusDocs[0];
      final request = statusDocs[1];
      final firstBlock = statusDocs[2];
      final secondBlock = statusDocs[3];
      if (firstBlock.exists || secondBlock.exists) return FriendStatus.blocked;
      if (friendship.exists) return FriendStatus.friends;
      if (!request.exists) return FriendStatus.none;
      final requesterId = request.data()?['requesterId']?.toString();
      return requesterId == user.uid
          ? FriendStatus.outgoing
          : FriendStatus.incoming;
    }
  }

  static String _pairId(String firstUid, String secondUid) {
    final pair = [firstUid, secondUid]..sort();
    return '${pair[0].length}:${pair[0]}${pair[1].length}:${pair[1]}';
  }

  static String _blockId(String firstUid, String secondUid) =>
      '${firstUid.length}:$firstUid${secondUid.length}:$secondUid';

  static Future<void> sendRequest(String userId) async {
    await _request('POST', '/api/friends/request', body: {'userId': userId});
  }

  static Future<void> respond({
    required String userId,
    required String action,
  }) async {
    await _request(
      'POST',
      '/api/friends/respond',
      body: {'userId': userId, 'action': action},
    );
  }

  static Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Map<String, String>? body,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('အရင်ဆုံး အကောင့်ဝင်ပါ။');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('အကောင့်အတည်ပြုမရပါ။ ပြန်ဝင်ပြီး ထပ်ကြိုးစားပါ။');
    }

    final baseUri = Uri.parse(
      '${backendBaseUrl.replaceFirst(RegExp(r'/+$'), '')}$path',
    );
    final uri = queryParameters == null
        ? baseUri
        : baseUri.replace(queryParameters: queryParameters);
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };
    final response = method == 'GET'
        ? await http.get(uri, headers: headers).timeout(_timeout)
        : await http
              .post(uri, headers: headers, body: jsonEncode(body))
              .timeout(_timeout);
    final responseBody = response.body.trim();
    if (responseBody.isEmpty) {
      throw Exception('Backend response မရှိပါ။ HTTP ${response.statusCode}');
    }
    dynamic decodedValue;
    try {
      decodedValue = jsonDecode(responseBody);
    } on FormatException {
      throw Exception(
        'Backend response မမှန်ကန်ပါ။ HTTP ${response.statusCode}',
      );
    }
    final decoded = decodedValue;
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backend response မမှန်ကန်ပါ။');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['error']?.toString() ?? 'Request မအောင်မြင်ပါ။');
    }
    return decoded;
  }
}
