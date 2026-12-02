import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'backend_config.dart';

enum FriendStatus { none, outgoing, incoming, friends }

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
    final json = await _request(
      'GET',
      '/api/friends',
      queryParameters: {'userId': userId},
    );
    return FriendOverview.fromJson(json);
  }

  static Future<FriendStatus> getStatus(String userId) async {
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
      _ => throw const FormatException('Friend status response မမှန်ကန်ပါ။'),
    };
  }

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
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backend response မမှန်ကန်ပါ။');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception(decoded['error']?.toString() ?? 'Request မအောင်မြင်ပါ။');
    }
    return decoded;
  }
}
