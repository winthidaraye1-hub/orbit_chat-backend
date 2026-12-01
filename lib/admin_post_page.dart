import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;

import 'app_language.dart';
import 'app_theme.dart';

class AdminPostPage extends StatefulWidget {
  const AdminPostPage({super.key});

  @override
  State<AdminPostPage> createState() => _AdminPostPageState();
}

class _AdminPostPageState extends State<AdminPostPage> {
  final _textController = TextEditingController();
  bool _isLoading = false;

  List<XFile> _pickedImages = [];
  XFile? _pickedVideo;

  // Cloudinary အတွက်
  final String cloudinaryCloudName = 'bz0rtmxx';
  final String cloudinaryUploadPreset = 'sukachat_images';

  // ပုံ ရွေးချယ်ခြင်း
  Future<void> _pickImages() async {
    final remaining = 5 - _pickedImages.length;
    if (remaining <= 0) return;

    final picker = ImagePicker();
    final picked = remaining == 1
        ? await picker.pickImage(source: ImageSource.gallery, imageQuality: 80)
        : null;
    final images = remaining == 1
        ? picked == null
              ? <XFile>[]
              : <XFile>[picked]
        : await picker.pickMultiImage(imageQuality: 80, limit: remaining);
    if (images.isEmpty) return;

    setState(() {
      _pickedImages = [..._pickedImages, ...images].take(5).toList();
      _pickedVideo = null;
    });
  }

  // ဗီဒီယို ရွေးချယ်ခြင်း (၃ မိနစ် ကန့်သတ်)
  Future<void> _pickVideo() async {
    final picked = await ImagePicker().pickVideo(
      source: ImageSource.gallery,
      maxDuration: const Duration(minutes: 3),
    );
    if (picked != null) {
      setState(() {
        _pickedVideo = picked;
        _pickedImages = [];
      });
    }
  }

  // မီဒီယာ တင်ခြင်း (Cloudinary)
  Future<String> _uploadMedia(XFile file) async {
    final uri = Uri.parse(
      'https://api.cloudinary.com/v1_1/$cloudinaryCloudName/auto/upload',
    );
    final request = http.MultipartRequest('POST', uri)
      ..fields['upload_preset'] = cloudinaryUploadPreset
      ..files.add(await http.MultipartFile.fromPath('file', file.path));

    final response = await request.send();
    final responseBody = await response.stream.bytesToString();
    if (response.statusCode != 200) {
      throw Exception('Upload failed: ${response.statusCode} $responseBody');
    }

    final jsonMap = jsonDecode(responseBody);
    if (jsonMap is! Map<String, dynamic>) {
      throw const FormatException('Upload response is invalid.');
    }
    final secureUrl = jsonMap['secure_url'];
    if (secureUrl is! String || secureUrl.isEmpty) {
      throw const FormatException('Upload response has no image URL.');
    }
    return secureUrl;
  }

  Future<void> _postAnnouncement() async {
    final text = _textController.text.trim();
    if (text.isEmpty && _pickedImages.isEmpty && _pickedVideo == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(
              context,
              'Add text, an image, or a video.',
              'စာသား၊ ပုံ သို့မဟုတ် ဗီဒီယို တစ်ခုခု ထည့်ပါ။',
            ),
          ),
          backgroundColor: appRed,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    final imageUrls = <String>[];
    String? videoUrl;

    try {
      // ၁။ မီဒီယာ ရှိရင် အရင်တင်မယ်
      if (_pickedImages.isNotEmpty) {
        for (final image in _pickedImages) {
          imageUrls.add(await _uploadMedia(image));
        }
      } else if (_pickedVideo != null) {
        videoUrl = await _uploadMedia(_pickedVideo!);
      }

      // ၂။ Firestore မှာ Post တင်မယ်
      await FirebaseFirestore.instance.collection('announcements').add({
        'text': text,
        'imageUrl': imageUrls.isNotEmpty ? imageUrls.first : videoUrl,
        'imageUrls': imageUrls,
        'mediaType': imageUrls.isNotEmpty
            ? 'image'
            : videoUrl != null
            ? 'video'
            : null,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'authorId': FirebaseAuth.instance.currentUser?.uid,
      });

      _textController.clear();
      setState(() {
        _pickedImages = [];
        _pickedVideo = null;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(context, 'Post published.', 'Post တင်ပြီးပါပြီ။'),
            ),
            backgroundColor: appGreen,
          ),
        );
        Navigator.pop(context); // တင်ပြီးရင် ပိတ်
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: appRed),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0D17),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0D17),
        title: Text(appText(context, 'Create a post', 'Post အသစ်တင်ရန်')),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _textController,
              maxLines: 5,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: appText(
                  context,
                  'Write a post...',
                  'အသိပေးချက် ရေးပါ...',
                ),
                hintStyle: const TextStyle(color: Colors.white54),
                filled: true,
                fillColor: const Color(0xFF1E1E2C),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),

            const SizedBox(height: 16),

            if (_pickedImages.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerRight,
                child: Text('${_pickedImages.length}/5'),
              ),
              const SizedBox(height: 8),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _pickedImages.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: _pickedImages.length == 1 ? 1 : 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 1.2,
                ),
                itemBuilder: (context, index) => Stack(
                  alignment: Alignment.topRight,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(_pickedImages[index].path),
                        width: double.infinity,
                        height: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.cancel, color: appRed),
                      onPressed: _isLoading
                          ? null
                          : () => setState(() => _pickedImages.removeAt(index)),
                    ),
                  ],
                ),
              ),
            ],

            if (_pickedVideo != null)
              Stack(
                alignment: Alignment.topRight,
                children: [
                  Container(
                    height: 100,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E2C),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.video_file, color: appGreen, size: 40),
                          SizedBox(width: 10),
                          Text(
                            appText(
                              context,
                              'Video selected',
                              'ဗီဒီယို ရွေးချယ်ပြီးပါပြီ',
                            ),
                            style: TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.cancel, color: appRed),
                    onPressed: () => setState(() => _pickedVideo = null),
                  ),
                ],
              ),

            const SizedBox(height: 16),

            // ခလုတ်များ (ပုံ/ဗီဒီယို ရွေးရန်)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isLoading || _pickedImages.length == 5
                        ? null
                        : _pickImages,
                    icon: const Icon(Icons.image, color: appYellow),
                    label: Text(
                      appText(
                        context,
                        'Images (${_pickedImages.length}/5)',
                        'ပုံ ${_pickedImages.length}/၅',
                      ),
                      style: const TextStyle(color: appYellow),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: appYellow),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isLoading ? null : _pickVideo,
                    icon: const Icon(Icons.video_library, color: appGreen),
                    label: Text(
                      appText(
                        context,
                        'Video (up to 3 minutes)',
                        'ဗီဒီယို (၃ မိနစ်)',
                      ),
                      style: const TextStyle(color: appGreen),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: appGreen),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 24),

            // တင်မယ့် ခလုတ်
            SizedBox(
              height: 50,
              child: FilledButton(
                onPressed: _isLoading ? null : _postAnnouncement,
                child: _isLoading
                    ? CircularProgressIndicator(
                        color: Theme.of(context).colorScheme.onPrimary,
                      )
                    : Text(
                        appText(context, 'Publish post', 'Post တင်မည်'),
                        style: const TextStyle(fontSize: 16),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
