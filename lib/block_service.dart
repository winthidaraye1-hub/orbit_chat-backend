import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;

import 'backend_config.dart';

class BlockOverview {
  const BlockOverview({required this.blocked, required this.blockedBy});

  final List<String> blocked;
  final List<String> blockedBy;

  Set<String> get blockedPeers => {...blocked, ...blockedBy};

  factory BlockOverview.fromJson(Map<String, dynamic> json) {
    final blocked = json['blocked'];
    final blockedBy = json['blockedBy'];
    return BlockOverview(
      blocked: blocked is List
          ? blocked.whereType<String>().where((id) => id.isNotEmpty).toList()
          : const <String>[],
      blockedBy: blockedBy is List
          ? blockedBy.whereType<String>().where((id) => id.isNotEmpty).toList()
          : const <String>[],
    );
  }
}

class BlockStatus {
  const BlockStatus({required this.blockedByMe, required this.blockedMe});

  final bool blockedByMe;
  final bool blockedMe;

  bool get isBlocked => blockedByMe || blockedMe;

  factory BlockStatus.fromJson(Map<String, dynamic> json) {
    final blockedByMe = json['blockedByMe'];
    final blockedMe = json['blockedMe'];
    if (blockedByMe is! bool || blockedMe is! bool) {
      throw const FormatException('Block status response မမှန်ကန်ပါ။');
    }
    return BlockStatus(blockedByMe: blockedByMe, blockedMe: blockedMe);
  }
}

class BlockService {
  static const _timeout = Duration(seconds: 30);

  static Future<BlockOverview> load() async {
    try {
      return BlockOverview.fromJson(await _request('GET'));
    } catch (_) {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) rethrow;
      final snapshot = await FirebaseFirestore.instance
          .collection('userBlocks')
          .get();
      final blocked = <String>[];
      final blockedBy = <String>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final blockerId = data['blockerId']?.toString();
        final blockedId = data['blockedId']?.toString();
        if (blockerId == user.uid &&
            blockedId != null &&
            blockedId.isNotEmpty) {
          blocked.add(blockedId);
        }
        if (blockedId == user.uid &&
            blockerId != null &&
            blockerId.isNotEmpty) {
          blockedBy.add(blockerId);
        }
      }
      return BlockOverview(blocked: blocked, blockedBy: blockedBy);
    }
  }

  static Future<BlockStatus> getStatus(String userId) async {
    try {
      return BlockStatus.fromJson(
        await _request(
          'GET',
          path: '/status',
          queryParameters: {'userId': userId},
        ),
      );
    } catch (_) {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) rethrow;
      final blockCollection = FirebaseFirestore.instance.collection(
        'userBlocks',
      );
      final pairId = _blockId(user.uid, userId);
      final reversePairId = _blockId(userId, user.uid);
      final snapshots = await Future.wait([
        blockCollection.doc(pairId).get(),
        blockCollection.doc(reversePairId).get(),
      ]);
      return BlockStatus(
        blockedByMe: snapshots[0].exists,
        blockedMe: snapshots[1].exists,
      );
    }
  }

  static String _blockId(String firstUid, String secondUid) =>
      '${firstUid.length}:$firstUid${secondUid.length}:$secondUid';

  static Future<void> block(String userId) async {
    await _request('POST', body: {'userId': userId, 'action': 'block'});
  }

  static Future<void> unblock(String userId) async {
    await _request('POST', body: {'userId': userId, 'action': 'unblock'});
  }

  static Future<Map<String, dynamic>> _request(
    String method, {
    String path = '',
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
      '${backendBaseUrl.replaceFirst(RegExp(r'/+$'), '')}/api/blocks',
    );
    final uri = baseUri.replace(
      path: '${baseUri.path}$path',
      queryParameters: queryParameters,
    );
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
