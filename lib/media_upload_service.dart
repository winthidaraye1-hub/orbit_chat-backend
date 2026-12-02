import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'backend_config.dart';

class MediaUploadService {
  static const _cacheControl = 'public, max-age=31536000, immutable';

  static Future<String> upload(XFile file, {required String category}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('အကောင့်ဝင်ပါ။');

    final idToken = await user.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw StateError('အကောင့်အတည်ပြုမရပါ။');
    }

    final fileSize = await file.length();
    final extension = file.name.split('.').last.toLowerCase();
    const inferredTypes = {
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
    };
    final contentType =
        inferredTypes[extension] ?? file.mimeType?.toLowerCase();
    if (contentType == null) {
      throw const FormatException(
        'ဖိုင်အမျိုးအစားကို မသိရှိပါ။ JPEG, PNG သို့မဟုတ် MP4 ဖြင့် ပြန်စမ်းပါ။',
      );
    }

    final uri = Uri.parse('$backendBaseUrl/api/storage/upload').replace(
      queryParameters: {
        'category': category,
        'contentType': contentType,
        'size': fileSize.toString(),
      },
    );
    final client = http.Client();
    try {
      final request = http.StreamedRequest('PUT', uri)
        ..contentLength = fileSize
        ..headers.addAll({
          'Authorization': 'Bearer $idToken',
          'Accept': 'application/json',
          'Content-Type': contentType,
          'Cache-Control': _cacheControl,
        });

      final uploadFuture = client.send(request);
      final streamFuture = request.sink
          .addStream(file.openRead())
          .whenComplete(request.sink.close);
      await streamFuture.timeout(const Duration(minutes: 4));
      final streamedResponse = await uploadFuture.timeout(
        const Duration(minutes: 4),
      );
      final responseBody = await streamedResponse.stream.bytesToString();
      final contentTypeHeader =
          streamedResponse.headers['content-type']?.toLowerCase() ?? '';
      if (contentTypeHeader.contains('text/html') ||
          responseBody.trimLeft().startsWith('<')) {
        throw StateError(
          streamedResponse.statusCode == 404
              ? 'Backend ကို upload route အသစ်ဖြင့် redeploy လုပ်ပါ။'
              : 'Backend မှ HTML response ပြန်လာနေပါသည်။',
        );
      }

      final data = jsonDecode(responseBody);
      if (data is! Map<String, dynamic>) {
        throw const FormatException('Backend response မမှန်ကန်ပါ။');
      }
      if (streamedResponse.statusCode < 200 ||
          streamedResponse.statusCode >= 300) {
        throw Exception(data['error']?.toString() ?? 'ဖိုင်တင်မရပါ။');
      }

      final publicUrl = data['publicUrl'];
      if (publicUrl is! String || publicUrl.isEmpty) {
        throw const FormatException('Public URL မရှိပါ။');
      }
      return publicUrl;
    } on HandshakeException {
      throw Exception(
        'Secure connection မရပါ။ Internet/VPN ကို စစ်ပြီး ထပ်ကြိုးစားပါ။',
      );
    } on SocketException {
      throw Exception(
        'Server ချိတ်ဆက်မရပါ။ Internet ကို စစ်ပြီး ထပ်ကြိုးစားပါ။',
      );
    } on TimeoutException {
      throw Exception('ဖိုင်တင်ချိန် ကျော်လွန်သွားပါသည်။');
    } finally {
      client.close();
    }
  }
}
