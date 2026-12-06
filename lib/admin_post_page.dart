import 'dart:io';

import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import 'app_language.dart';
import 'app_theme.dart';
import 'media_upload_service.dart';

class AdminPostPage extends StatefulWidget {
  const AdminPostPage({super.key});

  @override
  State<AdminPostPage> createState() => _AdminPostPageState();
}

class _AdminPostPageState extends State<AdminPostPage> {
  final _titleController = TextEditingController();
  final _textController = TextEditingController();
  bool _isLoading = false;
  String _textColor = 'white';
  String? _titleColor;

  List<XFile> _pickedImages = [];
  XFile? _pickedVideo;
  VideoPlayerController? _videoPreviewController;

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

    await _disposeVideoPreview();
    if (!mounted) return;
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
    if (picked == null) return;

    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.file(File(picked.path));
      await controller.initialize().timeout(const Duration(seconds: 20));
      await controller.setLooping(true);
    } catch (_) {
      await controller?.dispose();
      controller = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appText(
                context,
                'Video preview unavailable; the video can still be uploaded.',
                'ဗီဒီယို preview မရနိုင်ပါ၊ ဖိုင်ကိုတော့ တင်နိုင်ပါသေးသည်။',
              ),
            ),
          ),
        );
      }
    }

    if (!mounted) {
      await controller?.dispose();
      return;
    }

    await _disposeVideoPreview();
    if (!mounted) {
      await controller?.dispose();
      return;
    }
    setState(() {
      _pickedVideo = picked;
      _pickedImages = [];
      _videoPreviewController = controller;
    });
  }

  Future<void> _disposeVideoPreview() async {
    final controller = _videoPreviewController;
    _videoPreviewController = null;
    await controller?.dispose();
  }

  Future<void> _removePickedVideo() async {
    setState(() => _pickedVideo = null);
    await _disposeVideoPreview();
  }

  Future<void> _toggleVideoPreview() async {
    final controller = _videoPreviewController;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
  }

  Future<void> _postAnnouncement() async {
    final title = _titleController.text.trim();
    final text = _textController.text.trim();
    if (title.isEmpty &&
        text.isEmpty &&
        _pickedImages.isEmpty &&
        _pickedVideo == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appText(
              context,
              'Add a title, text, an image, or a video.',
              'ခေါင်းစဉ်၊ စာသား၊ ပုံ သို့မဟုတ် ဗီဒီယို တစ်ခုခု ထည့်ပါ။',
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
      await _videoPreviewController?.pause();
      // ၁။ မီဒီယာ ရှိရင် အရင်တင်မယ်
      if (_pickedImages.isNotEmpty) {
        for (final image in _pickedImages) {
          imageUrls.add(
            await MediaUploadService.upload(image, category: 'post'),
          );
        }
      } else if (_pickedVideo != null) {
        videoUrl = await MediaUploadService.upload(
          _pickedVideo!,
          category: 'post',
        );
      }

      // ၂။ Firestore မှာ Post တင်မယ်
      await FirebaseFirestore.instance.collection('announcements').add({
        'title': title,
        'titleColor': _titleColor,
        'text': text,
        'textColor': _textColor,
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
      _titleController.clear();
      await _disposeVideoPreview();
      if (!mounted) return;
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
    _titleController.dispose();
    _textController.dispose();
    _videoPreviewController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final imagePreviewHeight = _pickedImages.length == 1
        ? 150.0
        : _pickedImages.length > 1
        ? 140.0
        : 0.0;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: theme.scaffoldBackgroundColor,
        title: Text(appText(context, 'Create a post', 'Post အသစ်တင်ရန်')),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: _inputBoxDecoration(_titleColor, theme),
                    clipBehavior: Clip.antiAlias,
                    child: TextField(
                      controller: _titleController,
                      maxLength: 30,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(
                        color: _titleColor == null
                            ? theme.colorScheme.onSurface
                            : postComposerTextColorFor(
                                _titleColor!,
                                brightness,
                              ),
                        fontWeight: FontWeight.bold,
                      ),
                      decoration: InputDecoration(
                        labelText: appText(context, 'Title', 'ခေါင်းစဉ်'),
                        hintText: appText(
                          context,
                          'Add a title',
                          'ခေါင်းစဉ်ရေးပါ',
                        ),
                        counterText: '',
                        filled: false,
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _buildColorPickerButton(
                  selectedColor: _titleColor,
                  tooltip: appText(
                    context,
                    'Choose title color',
                    'ခေါင်းစဉ်အရောင်ရွေးရန်',
                  ),
                  onSelected: (color) => setState(() => _titleColor = color),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _titleController,
                builder: (context, value, _) => Text(
                  '${value.text.characters.length}/30',
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Container(
                    decoration: _inputBoxDecoration(_textColor, theme),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: _textController,
                          minLines: 5,
                          maxLines: 10,
                          textAlignVertical: TextAlignVertical.top,
                          style: TextStyle(
                            color: postComposerTextColorFor(
                              _textColor,
                              brightness,
                            ),
                          ),
                          decoration: InputDecoration(
                            hintText: appText(
                              context,
                              'Write a post...',
                              'စာသားရေးပါ',
                            ),
                            hintStyle: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            filled: false,
                            contentPadding: const EdgeInsets.all(16),
                            border: const OutlineInputBorder(
                              borderRadius: BorderRadius.zero,
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        if (_pickedImages.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: SizedBox(
                              height: imagePreviewHeight,
                              child: GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: _pickedImages.length,
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: _pickedImages.length == 1
                                          ? 1
                                          : _pickedImages.length <= 2
                                          ? 2
                                          : 3,
                                      crossAxisSpacing: 6,
                                      mainAxisSpacing: 6,
                                      childAspectRatio:
                                          _pickedImages.length <= 2 ? 1.6 : 1.8,
                                    ),
                                itemBuilder: (context, index) => Stack(
                                  alignment: Alignment.topRight,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.zero,
                                      child: Image.file(
                                        File(_pickedImages[index].path),
                                        width: double.infinity,
                                        height: double.infinity,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.cancel,
                                        color: appRed,
                                      ),
                                      onPressed: _isLoading
                                          ? null
                                          : () => setState(
                                              () =>
                                                  _pickedImages.removeAt(index),
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (_pickedVideo != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: SizedBox(
                              height: 160,
                              child: Stack(
                                fit: StackFit.expand,
                                alignment: Alignment.topRight,
                                children: [
                                  _buildVideoPreview(),
                                  Positioned(
                                    top: 0,
                                    right: 0,
                                    child: IconButton(
                                      icon: const Icon(
                                        Icons.cancel,
                                        color: appRed,
                                      ),
                                      onPressed: _isLoading
                                          ? null
                                          : _removePickedVideo,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _buildColorPickerButton(
                  selectedColor: _textColor,
                  tooltip: appText(
                    context,
                    'Choose post text color',
                    'စာသားအရောင်ရွေးရန်',
                  ),
                  onSelected: (color) => setState(() => _textColor = color),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // ခလုတ်များ (ပုံ/ဗီဒီယို ရွေးရန်)
            Row(
              children: [
                Expanded(
                  child: _buildMediaPickerButton(
                    theme: theme,
                    onPressed: _isLoading || _pickedImages.length == 5
                        ? null
                        : _pickImages,
                    icon: Icons.image,
                    label: appText(
                      context,
                      'Images (${_pickedImages.length}/5)',
                      'ပုံ ${_pickedImages.length}/၅',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildMediaPickerButton(
                    theme: theme,
                    onPressed: _isLoading ? null : _pickVideo,
                    icon: Icons.video_library,
                    label: appText(
                      context,
                      'Video (up to 3 minutes)',
                      'ဗီဒီယို (၃ မိနစ်)',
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

  Widget _buildVideoPreview() {
    final controller = _videoPreviewController;
    return ClipRect(
      child: GestureDetector(
        onTap: _toggleVideoPreview,
        child: Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null &&
                  controller.value.isInitialized &&
                  controller.value.aspectRatio > 0)
                Center(
                  child: AspectRatio(
                    aspectRatio: controller.value.aspectRatio,
                    child: VideoPlayer(controller),
                  ),
                )
              else
                Center(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.video_file,
                        color: Theme.of(context).colorScheme.onSurface,
                        size: 36,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _pickedVideo?.name ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (controller != null &&
                  controller.value.isInitialized &&
                  controller.value.aspectRatio > 0)
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, value, _) => Center(
                    child: Icon(
                      value.isPlaying ? Icons.pause_circle : Icons.play_circle,
                      color: Colors.white,
                      size: 42,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuButton<String> _buildColorPickerButton({
    required String? selectedColor,
    required String tooltip,
    required ValueChanged<String> onSelected,
  }) {
    final theme = Theme.of(context);
    final iconColor = selectedColor == null
        ? theme.colorScheme.primary
        : postComposerTextColorFor(selectedColor, theme.brightness);
    return PopupMenuButton<String>(
      enabled: !_isLoading,
      tooltip: tooltip,
      icon: Icon(Icons.color_lens, color: iconColor),
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final entry in postTextColorSwatches.entries)
          PopupMenuItem<String>(
            value: entry.key,
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: entry.value,
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(entry.key)),
                if (selectedColor == entry.key)
                  Icon(Icons.check, color: theme.colorScheme.onSurface),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildMediaPickerButton({
    required ThemeData theme,
    required VoidCallback? onPressed,
    required IconData icon,
    required String label,
  }) {
    final backgroundColor = theme.colorScheme.surfaceContainerHighest;
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.18),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          backgroundColor: backgroundColor,
          foregroundColor: theme.colorScheme.onSurface,
          side: BorderSide(color: theme.colorScheme.outlineVariant),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }

  BoxDecoration _inputBoxDecoration(String? colorName, ThemeData theme) {
    final shadowColor = colorName == null
        ? theme.colorScheme.onSurface
        : postComposerTextColorFor(colorName, theme.brightness);
    return BoxDecoration(
      color: theme.scaffoldBackgroundColor,
      border: Border.all(color: theme.colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(12),
      boxShadow: [
        BoxShadow(
          color: shadowColor.withValues(alpha: 0.3),
          blurRadius: 12,
          spreadRadius: 1,
          offset: const Offset(0, 3),
        ),
      ],
    );
  }
}
