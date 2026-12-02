import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'backend_config.dart';

class MediaUploadService {
  static const _cacheControl = 'public, max-age=31536000, immutable';
  static const _contentTypes = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'mp4': 'video/mp4',
    'mov': 'video/quicktime',
    'webm': 'video/webm',
    'm4a': 'audio/mp4',
    'aac': 'audio/aac',
    'mp3': 'audio/mpeg',
    'wav': 'audio/wav',
    'ogg': 'audio/ogg',
    'opus': 'audio/ogg',
  };

  static Future<String> upload(XFile file, {required String category}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('အကောင့်ဝင်ပြီးမှ ဖိုင်တင်နိုင်ပါသည်။');

    final size = await file.length();
    final extension = file.name.split('.').last.toLowerCase();
    final contentType =
        _contentTypes[extension] ?? file.mimeType?.toLowerCase();
    if (contentType == null || !_contentTypes.values.contains(contentType)) {
      throw const FormatException('ဤဖိုင်အမျိုးအစားကို တင်၍မရပါ။');
    }

    final idToken = await user.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw StateError('အကောင့်အတည်ပြုမရပါ။ ပြန်ဝင်ပြီး ထပ်ကြိုးစားပါ။');
    }

    final client = http.Client();
    try {
      final presignResponse = await client.post(
        Uri.parse('$backendBaseUrl/api/storage/presign'),
        headers: {
          'Authorization': 'Bearer $idToken',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'category': category,
          'contentType': contentType,
          'size': size,
        }),
      );
      final presignData = _decodeResponse(presignResponse.body);
      if (presignResponse.statusCode != 200) {
        throw Exception(
          presignData['error']?.toString() ?? 'Upload URL တောင်းမရပါ။',
        );
      }

      final uploadUrl = presignData['uploadUrl'];
      final publicUrl = presignData['publicUrl'];
      if (uploadUrl is! String ||
          uploadUrl.isEmpty ||
          publicUrl is! String ||
          publicUrl.isEmpty) {
        throw const FormatException('Upload URL response မမှန်ကန်ပါ။');
      }

      final request = http.StreamedRequest('PUT', Uri.parse(uploadUrl))
        ..contentLength = size
        ..headers.addAll({
          'Content-Type': contentType,
          'Cache-Control': _cacheControl,
        });
      final uploadResponseFuture = client.send(request);
      try {
        await request.sink.addStream(file.openRead());
      } finally {
        await request.sink.close();
      }
      final uploadResponse = await uploadResponseFuture;
      if (uploadResponse.statusCode < 200 || uploadResponse.statusCode >= 300) {
        throw Exception('R2 သို့ ဖိုင်တင်မရပါ (${uploadResponse.statusCode})။');
      }
      return publicUrl;
    } finally {
      client.close();
    }
  }

  static Map<String, dynamic> _decodeResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backend response မမှန်ကန်ပါ။');
    }
    return decoded;
  }
}
