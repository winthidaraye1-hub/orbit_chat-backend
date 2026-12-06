import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:permission_handler/permission_handler.dart';

import 'ai_chat_page.dart';
import 'app_language.dart';
import 'app_theme.dart';
import 'backend_config.dart';
import 'media_upload_service.dart';
import 'dm_service.dart';

bool _canTransitionCallStatus(Object? currentStatus, String nextStatus) {
  if (nextStatus == 'connecting' || nextStatus == 'rejected') {
    return currentStatus == 'ringing';
  }
  if (nextStatus == 'connected') {
    return ['ringing', 'connecting', 'connected'].contains(currentStatus);
  }
  if (nextStatus == 'ended') {
    return ['ringing', 'connecting', 'connected'].contains(currentStatus);
  }
  return false;
}

class ChatScreen extends StatefulWidget {
  final String chatId;
  final String otherUserName;
  final String otherUserPhoto;
  final String otherUid;
  final bool isGroupChat;
  final List<String> groupParticipantIds;

  const ChatScreen({
    super.key,
    required this.chatId,
    required this.otherUid,
    required this.otherUserName,
    required this.otherUserPhoto,
    this.isGroupChat = false,
    this.groupParticipantIds = const [],
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final DmService _dmService = DmService();
  final String currentUid = FirebaseAuth.instance.currentUser!.uid;
  bool _isUploading = false;
  bool _checkingBlockStatus = true;
  bool _refreshingBlockStatus = false;
  bool _chatListenersStarted = false;
  bool _isBlocked = false;
  Object? _blockStatusError;
  Timer? _blockStatusTimer;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
  _unreadMessagesSubscription;
  final Set<String> _seenUpdatesInFlight = <String>{};
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _chatSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _otherUserSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _onlineStatusSubscription;
  String? _handledIncomingCallId;

  // Reply အတွက်
  String? _replyToMessageId;
  String? _replyToText;

  // အသံဖမ်းခြင်းအတွက်
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  String? _recordPath;

  // Typing နဲ့ Online Status အတွက်
  bool _isOtherUserTyping = false;
  bool _isOtherUserOnline = false;
  String _lastSeenText = '';
  Timer? _typingTimer;

  // အရောင်သတ်မှတ်ချက်များ
  final Color colorYellow = appYellow;
  final Color colorGreen = appGreen;
  final Color colorRed = appRed;
  Color get bgColor => Theme.of(context).scaffoldBackgroundColor;
  Color get cardColor => Theme.of(context).colorScheme.surface;
  Color get myMessageColor => Theme.of(context).colorScheme.primaryContainer;
  Color get textColor => Theme.of(context).colorScheme.onSurface;
  Color get secondaryTextColor =>
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65);

  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _messageController.addListener(() {
      if (mounted) {
        setState(() {
          _hasText = _messageController.text.trim().isNotEmpty;
        });
      }
    });
    if (widget.isGroupChat) {
      _checkingBlockStatus = false;
      _chatListenersStarted = true;
      _listenForUnreadMessages();
    } else {
      _refreshBlockStatus();
      _blockStatusTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _refreshBlockStatus(),
      );
    }
  }

  @override
  void dispose() {
    _unreadMessagesSubscription?.cancel();
    _chatSubscription?.cancel();
    _otherUserSubscription?.cancel();
    _onlineStatusSubscription?.cancel();
    _blockStatusTimer?.cancel();
    _typingTimer?.cancel();
    _messageController.dispose();
    _audioRecorder.dispose();
    _updateTypingStatus(false);
    super.dispose();
  }

  Future<void> _refreshBlockStatus() async {
    if (widget.isGroupChat) return;
    if (_refreshingBlockStatus) return;
    _refreshingBlockStatus = true;
    try {
      final isBlocked = await _dmService.isChatBlocked(widget.chatId);
      if (!mounted) return;
      setState(() {
        _checkingBlockStatus = false;
        _isBlocked = isBlocked;
        _blockStatusError = null;
      });
      if (isBlocked) {
        _stopChatListeners();
      } else if (!_chatListenersStarted) {
        _listenForIncomingCalls();
        _listenForUnreadMessages();
        _listenToTypingStatus();
        _listenToOnlineStatus();
        _chatListenersStarted = true;
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _checkingBlockStatus = false;
        _blockStatusError = error;
      });
      _stopChatListeners();
      _listenForUnreadMessages();
    } finally {
      _refreshingBlockStatus = false;
    }
  }

  void _stopChatListeners() {
    _chatSubscription?.cancel();
    _unreadMessagesSubscription?.cancel();
    _otherUserSubscription?.cancel();
    _onlineStatusSubscription?.cancel();
    _chatSubscription = null;
    _unreadMessagesSubscription = null;
    _otherUserSubscription = null;
    _onlineStatusSubscription = null;
    _chatListenersStarted = false;
  }

  Future<bool> _ensureNotBlocked({
    bool allowWhenStatusUnavailable = false,
  }) async {
    if (widget.isGroupChat) return true;
    try {
      final isBlocked = await _dmService.isChatBlocked(widget.chatId);
      if (!mounted) return false;
      setState(() {
        _checkingBlockStatus = false;
        _isBlocked = isBlocked;
        _blockStatusError = null;
      });
      if (isBlocked) {
        _stopChatListeners();
        _showNotice('Block အခြေအနေကြောင့် ဆက်သွယ်၍ မရပါ။', colorRed);
        return false;
      }
      if (!_chatListenersStarted) {
        _listenForIncomingCalls();
        _listenForUnreadMessages();
        _listenToTypingStatus();
        _listenToOnlineStatus();
        _chatListenersStarted = true;
      }
      return true;
    } catch (error) {
      if (mounted) {
        setState(() => _blockStatusError = error);
        _stopChatListeners();
        _listenForUnreadMessages();
        _showNotice(
          allowWhenStatusUnavailable
              ? 'Block အခြေအနေ စစ်မရပါ။ Server မှာ စစ်ဆေးပြီး စာပို့ကြည့်ပါမည်။'
              : 'Block အခြေအနေ စစ်မရပါ။ $error',
          allowWhenStatusUnavailable ? colorYellow : colorRed,
        );
      }
      return allowWhenStatusUnavailable;
    }
  }

  // ---- စာတွေကို ဖတ်ပြီးကြောင်း Update လုပ်တဲ့ Function ----
  void _listenForUnreadMessages() {
    _unreadMessagesSubscription?.cancel();
    _unreadMessagesSubscription = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .collection('messages')
        .where('seen', isEqualTo: false)
        .snapshots()
        .listen(
          (snapshot) {
            final unreadMessages = snapshot.docs.where((doc) {
              return doc.data()['senderId'] != currentUid &&
                  !_seenUpdatesInFlight.contains(doc.id);
            }).take(450).toList();
            if (unreadMessages.isEmpty) return;

            final messageIds = unreadMessages
                .map((message) => message.id)
                .toList();
            for (final message in unreadMessages) {
              _seenUpdatesInFlight.add(message.id);
            }
            unawaited(
              _commitSeenUpdates(messageIds),
            );
          },
          onError: (Object error) {
            if (mounted) {
              _showNotice('Seen အခြေအနေ ပြင်မရပါ။ $error', colorRed);
            }
          },
        );
  }

  Future<void> _commitSeenUpdates(List<String> messageIds) async {
    try {
      await _dmService.markMessagesSeen(widget.chatId, messageIds);
    } catch (error) {
      if (mounted) {
        _showNotice('Seen အခြေအနေ သိမ်းမရပါ။ $error', colorRed);
      }
    } finally {
      _seenUpdatesInFlight.removeAll(messageIds);
    }
  }

  // ---- တစ်ဖက်လူ စာရိုက်နေလား စောင့်ကြည့်မယ် ----
  void _listenToTypingStatus() {
    _otherUserSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(widget.otherUid)
        .snapshots()
        .listen((doc) {
          if (doc.exists) {
            final isTyping = doc.data()?['isTyping'] ?? false;
            if (mounted) setState(() => _isOtherUserTyping = isTyping);
          }
        });
  }

  // ---- တစ်ဖက်လူ အွန်လိုင်းရှိမရှိ စောင့်ကြည့်မယ် ----
  void _listenToOnlineStatus() {
    _onlineStatusSubscription = FirebaseFirestore.instance
        .collection('users')
        .doc(widget.otherUid)
        .snapshots()
        .listen((doc) {
          if (doc.exists && mounted) {
            final data = doc.data();
            final isOnline = data?['isOnline'] ?? false;
            final lastSeen = data?['lastSeen'];

            setState(() {
              _isOtherUserOnline = isOnline;

              if (!isOnline && lastSeen != null) {
                DateTime dt = (lastSeen as Timestamp).toDate();
                Duration diff = DateTime.now().difference(dt);

                if (diff.inMinutes < 1) {
                  _lastSeenText = 'ခုလေးတင်ပဲ ထွက်သွားတယ်';
                } else if (diff.inMinutes < 60) {
                  _lastSeenText =
                      'လွန်ခဲ့တဲ့ ${diff.inMinutes} မိနစ်က ထွက်သွားတယ်';
                } else if (diff.inHours < 24) {
                  _lastSeenText =
                      'လွန်ခဲ့တဲ့ ${diff.inHours} နာရီက ထွက်သွားတယ်';
                } else {
                  _lastSeenText =
                      '${dt.day}/${dt.month}/${dt.year} က ထွက်သွားတယ်';
                }
              }
            });
          }
        });
  }

  // ---- ကိုယ်စာရိုက်နေတဲ့အခါ Update လုပ်မယ် ----
  void _updateTypingStatus(bool isTyping) {
    FirebaseFirestore.instance
        .collection('users')
        .doc(currentUid)
        .update({'isTyping': isTyping})
        .catchError((_) {});
  }

  void _onTextChanged(String text) {
    _updateTypingStatus(text.isNotEmpty);

    if (_typingTimer?.isActive ?? false) _typingTimer!.cancel();
    _typingTimer = Timer(const Duration(seconds: 2), () {
      _updateTypingStatus(false);
    });
  }

  // ---- မက်ဆေ့ချ် ပို့ခြင်း ----
  Future<void> _sendMessage({
    String? text,
    String? mediaUrl,
    String? mediaType,
  }) async {
    if ((text == null || text.trim().isEmpty) && mediaUrl == null) return;

    final pendingReplyId = _replyToMessageId;
    final pendingReplyText = _replyToText;

    final clearDraft = text != null && text.trim().isNotEmpty;
    final draftBeforeSend = _messageController.text;
    if (clearDraft) {
      _messageController.clear();
      _updateTypingStatus(false);
      setState(() {
        _replyToMessageId = null;
        _replyToText = null;
      });
    }

    try {
      await _dmService.sendChatMessage(
        widget.chatId,
        text: text?.trim() ?? '',
        mediaUrl: mediaUrl,
        mediaType: mediaType,
        replyToId: pendingReplyId,
        replyToText: pendingReplyText,
      );
      if (!clearDraft && mounted) {
        setState(() {
          _replyToMessageId = null;
          _replyToText = null;
        });
      }

      if (text != null && text.trim().isNotEmpty) {
        final recipients = widget.isGroupChat
            ? widget.groupParticipantIds.where((uid) => uid != currentUid)
            : <String>[widget.otherUid];
        for (final recipientId in recipients) {
          unawaited(_sendNotificationToOther(recipientId, text.trim()));
        }
      }
    } catch (error) {
      if (clearDraft &&
          mounted &&
          _messageController.text.isEmpty &&
          draftBeforeSend.isNotEmpty) {
        _messageController.text = draftBeforeSend;
        _updateTypingStatus(draftBeforeSend.trim().isNotEmpty);
        setState(() {
          _replyToMessageId = pendingReplyId;
          _replyToText = pendingReplyText;
        });
      }
      if (mounted) {
        _showNotice('စာပို့မရပါ။ $error', colorRed);
      }
    }
  }

  // Reaction ပေးတဲ့ Function
  Future<void> _addReaction(String messageId, String emoji) async {
    final messageRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .collection('messages')
        .doc(messageId);

    await messageRef.update({'reactions.$currentUid': emoji});
  }

  // စာဖျက်တဲ့ Function
  Future<void> _deleteMessage(String messageId) async {
    try {
      await FirebaseFirestore.instance
          .collection('chats')
          .doc(widget.chatId)
          .collection('messages')
          .doc(messageId)
          .delete();
      if (mounted) _showNotice('စာကို ဖျက်လိုက်ပါပြီ။', colorGreen);
    } catch (e) {
      if (mounted) _showNotice('ဖျက်၍ မရပါ။', colorRed);
    }
  }

  // ---- မီဒီယာ တင်ခြင်း (R2) ----
  Future<void> _uploadMedia(String filePath, String type) async {
    try {
      if (!await _ensureNotBlocked(allowWhenStatusUnavailable: true)) return;
      setState(() => _isUploading = true);
      final url = await MediaUploadService.upload(
        XFile(filePath),
        category: 'chat',
      );
      await _sendMessage(mediaUrl: url, mediaType: type);
    } catch (e) {
      _showNotice('ဖိုင်တင်၍ မရပါ။ ထပ်ကြိုးစားပါ။', colorRed);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  // ---- ပုံ / ဗီဒီယို ရွေးချယ်ခြင်း ----
  Future<void> _pickMedia(String type) async {
    final ImagePicker picker = ImagePicker();
    XFile? pickedFile;

    if (type == 'image') {
      pickedFile = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 82,
      );
    } else if (type == 'video') {
      pickedFile = await picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 3),
      );
    }

    if (pickedFile != null) {
      await _uploadMedia(pickedFile.path, type);
    }
  }

  // ---- အသံဖမ်းခြင်း ----
  Future<void> _startRecording() async {
    try {
      if (!await _ensureNotBlocked(allowWhenStatusUnavailable: true)) return;
      if (await _audioRecorder.hasPermission()) {
        final dir = await getTemporaryDirectory();
        _recordPath =
            '${dir.path}/audio_${DateTime.now().millisecondsSinceEpoch}.m4a';

        await _audioRecorder.start(const RecordConfig(), path: _recordPath!);
        setState(() => _isRecording = true);
      }
    } catch (e) {
      _showNotice('အသံဖမ်း၍ မရပါ။', colorRed);
    }
  }

  Future<void> _stopRecording() async {
    try {
      final path = await _audioRecorder.stop();
      setState(() => _isRecording = false);
      if (path != null) {
        await _uploadMedia(path, 'audio');
      }
    } catch (e) {
      _showNotice('အသံသိမ်း၍ မရပါ။', colorRed);
    }
  }

  // ---- Audio / video call ----
  Future<bool> _requestCallPermissions({required bool isVideo}) async {
    final permissions = <Permission>[
      Permission.microphone,
      if (isVideo) Permission.camera,
    ];
    final results = await permissions.request();
    final granted = results.values.every((status) => status.isGranted);
    if (!granted) {
      _showNotice(
        'ဖုန်းခေါ်ရန် မိုက်ခရိုဖုန်း${isVideo ? ' နှင့် ကင်မရာ' : ''} ခွင့်ပြုချက် လိုအပ်ပါသည်။',
        colorRed,
      );
    }
    return granted;
  }

  Future<void> _startAudioCall() => _startCall(isVideo: false);
  Future<void> _startVideoCall() => _startCall(isVideo: true);

  Future<void> _startCall({required bool isVideo}) async {
    if (!await _ensureNotBlocked()) return;
    if (!await _requestCallPermissions(isVideo: isVideo)) return;

    final chatRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId);
    final callId = chatRef.collection('calls').doc().id;
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final chatSnapshot = await transaction.get(chatRef);
        final data = chatSnapshot.data();
        final participants =
            (data?['participantIds'] as List<dynamic>?)
                ?.whereType<String>()
                .toList() ??
            const <String>[];
        if (!chatSnapshot.exists ||
            !participants.contains(currentUid) ||
            !participants.contains(widget.otherUid)) {
          throw StateError('ဤစကားဝိုင်းမှ ဖုန်းခေါ်၍ မရပါ။');
        }

        final activeCall = data?['activeCall'];
        if (activeCall is Map &&
            [
              'ringing',
              'connecting',
              'connected',
            ].contains(activeCall['status'])) {
          throw StateError('လက်ရှိတွင် ဖုန်းခေါ်ဆိုမှုတစ်ခု ရှိနေပါသည်။');
        }

        transaction.update(chatRef, {
          'activeCall': {
            'callId': callId,
            'channelName': callId,
            'callerUid': currentUid,
            'callerName':
                FirebaseAuth.instance.currentUser?.displayName ??
                'BoAungDin user',
            'receiverUid': widget.otherUid,
            'isVideo': isVideo,
            'status': 'ringing',
            'createdAt': FieldValue.serverTimestamp(),
          },
        });
      });

      if (!mounted) return;
      await _openCall(
        callId: callId,
        channelName: callId,
        isVideo: isVideo,
        otherUserName: widget.otherUserName,
      );
    } catch (error) {
      if (mounted) _showNotice('ဖုန်းခေါ်၍ မရပါ။ $error', colorRed);
    }
  }

  void _listenForIncomingCalls() {
    _chatSubscription = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .snapshots()
        .listen(
          (snapshot) {
            final activeCall = snapshot.data()?['activeCall'];
            if (activeCall is! Map ||
                activeCall['status'] != 'ringing' ||
                activeCall['receiverUid'] != currentUid ||
                activeCall['callerUid'] == currentUid) {
              _handledIncomingCallId = null;
              return;
            }

            final callId = activeCall['callId'];
            if (callId is! String || callId == _handledIncomingCallId) return;
            _handledIncomingCallId = callId;
            final call = Map<String, dynamic>.from(activeCall);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _handleIncomingCall(call);
            });
          },
          onError: (Object error) {
            debugPrint('Incoming call listener failed: $error');
          },
        );
  }

  Future<void> _handleIncomingCall(Map<String, dynamic> call) async {
    if (!await _ensureNotBlocked()) return;
    if (!mounted) return;
    final callId = call['callId'] as String;
    final isVideo = call['isVideo'] == true;
    final callerName = call['callerName'] as String? ?? widget.otherUserName;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(isVideo ? 'အဝင် video call' : 'အဝင်ဖုန်းခေါ်ဆိုမှု'),
        content: Text(
          '$callerName က ${isVideo ? 'video' : 'အသံ'} call ခေါ်နေပါသည်။',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ငြင်းပယ်မည်'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('လက်ခံမည်'),
          ),
        ],
      ),
    );
    if (!mounted) return;

    final chatRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId);
    if (accepted != true) {
      await _updateCallStatus(chatRef, callId, 'rejected');
      return;
    }
    if (!await _requestCallPermissions(isVideo: isVideo)) {
      await _updateCallStatus(chatRef, callId, 'rejected');
      return;
    }

    final callStillRinging = await _updateCallStatus(
      chatRef,
      callId,
      'connecting',
    );
    if (!callStillRinging) {
      _showNotice('ခေါ်ဆိုမှု ပြီးဆုံးသွားပါပြီ။', colorRed);
      return;
    }
    final channelName = call['channelName'];
    if (channelName is! String || channelName.isEmpty) {
      await _updateCallStatus(chatRef, callId, 'ended');
      _showNotice('Call channel အချက်အလက် မမှန်ကန်ပါ။', colorRed);
      return;
    }
    await _openCall(
      callId: callId,
      channelName: channelName,
      isVideo: isVideo,
      otherUserName: callerName,
    );
  }

  Future<void> _openCall({
    required String callId,
    required String channelName,
    required bool isVideo,
    required String otherUserName,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AgoraCallScreen(
          chatId: widget.chatId,
          otherUid: widget.otherUid,
          callId: callId,
          channelName: channelName,
          isVideo: isVideo,
          otherUserName: otherUserName,
        ),
      ),
    );
  }

  Future<bool> _updateCallStatus(
    DocumentReference<Map<String, dynamic>> chatRef,
    String callId,
    String status,
  ) async {
    return FirebaseFirestore.instance.runTransaction((transaction) async {
      final snapshot = await transaction.get(chatRef);
      final activeCall = snapshot.data()?['activeCall'];
      if (activeCall is! Map ||
          activeCall['callId'] != callId ||
          !_canTransitionCallStatus(activeCall['status'], status)) {
        return false;
      }
      transaction.update(chatRef, {'activeCall.status': status});
      return true;
    });
  }

  Future<void> _sendNotificationToOther(String otherUid, String message) async {
    try {
      final userDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(otherUid)
          .get();
      final fcmToken = userDoc.data()?['fcmToken'];

      if (fcmToken == null || fcmToken.isEmpty) return;

      final response = await http.post(
        Uri.parse(
          'https://sukachat-backend.onrender.com/api/send-notification',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'fcmToken': fcmToken,
          'title':
              FirebaseAuth.instance.currentUser?.displayName ?? 'BoAungDin',
          'body': message,
          'data': {'chatId': widget.chatId, 'senderId': currentUid},
        }),
      );

      if (response.statusCode == 200) {
        print('Notification ပို့ပြီးပါပြီ');
      }
    } catch (e) {
      print('Notification ပို့မရပါ: $e');
    }
  }

  void _showNotice(String text, Color bgColor) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: bgColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ---- စာကို ဖိရင် ပေါ်လာမယ့် Menu (Reaction + Options) ----
  void _showMessageOptions(
    BuildContext context,
    String messageId,
    String messageText,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 15,
                  horizontal: 20,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: ['❤️', '😂', '😮', '😢', '😡', '👍'].map((emoji) {
                    return GestureDetector(
                      onTap: () {
                        Navigator.pop(context);
                        _addReaction(messageId, emoji);
                      },
                      child: Text(emoji, style: const TextStyle(fontSize: 30)),
                    );
                  }).toList(),
                ),
              ),
              Divider(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.12),
              ),
              ListTile(
                leading: Icon(
                  Icons.copy,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                title: Text(
                  'Copy',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: messageText));
                  Navigator.pop(context);
                  _showNotice('စာသားကို ကူးယူပြီးပါပြီ။', colorGreen);
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.reply,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                title: Text(
                  'Reply',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  setState(() {
                    _replyToMessageId = messageId;
                    _replyToText = messageText;
                  });
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete, color: appRed),
                title: const Text(
                  'Delete',
                  style: const TextStyle(color: appRed),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _deleteMessage(messageId);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundImage:
                  !widget.isGroupChat && widget.otherUserPhoto.isNotEmpty
                  ? NetworkImage(widget.otherUserPhoto)
                  : null,
              child: widget.isGroupChat
                  ? const Icon(Icons.groups_outlined)
                  : widget.otherUserPhoto.isEmpty
                  ? Text(
                      widget.otherUserName[0],
                      style: TextStyle(color: colorYellow),
                    )
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.otherUserName,
                    style: TextStyle(
                      color: textColor,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (widget.isGroupChat)
                    Text(
                      '${widget.groupParticipantIds.length} ${appText(context, 'members', 'ယောက်')}',
                      style: TextStyle(color: secondaryTextColor, fontSize: 12),
                    )
                  else if (_isOtherUserTyping)
                    Text(
                      'စာရိုက်နေသည်...',
                      style: TextStyle(color: colorGreen, fontSize: 12),
                    )
                  else if (_isOtherUserOnline)
                    Text(
                      'အွန်လိုင်းရှိသည်',
                      style: TextStyle(color: colorGreen, fontSize: 12),
                    )
                  else
                    Text(
                      _lastSeenText,
                      style: TextStyle(color: secondaryTextColor, fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (!widget.isGroupChat)
            IconButton(
              tooltip: 'Voice Call',
              icon: Icon(Icons.call, color: textColor),
              onPressed:
                  _checkingBlockStatus ||
                      _isBlocked ||
                      _blockStatusError != null
                  ? null
                  : _startAudioCall,
            ),
          IconButton(
            tooltip: 'Suka AI Agent',
            icon: Icon(Icons.auto_awesome, color: textColor),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AiChatPage()),
              );
            },
          ),
          if (!widget.isGroupChat)
            IconButton(
              tooltip: 'Video Call',
              icon: Icon(Icons.videocam, color: textColor),
              onPressed:
                  _checkingBlockStatus ||
                      _isBlocked ||
                      _blockStatusError != null
                  ? null
                  : _startVideoCall,
            ),
        ],
      ),
      body: _checkingBlockStatus && !widget.isGroupChat
          ? const Center(child: CircularProgressIndicator())
          : _isBlocked
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Block အခြေအနေကြောင့် ဒီစကားဝိုင်းကို အသုံးမပြုနိုင်ပါ။',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                if (_blockStatusError != null && !widget.isGroupChat)
                  MaterialBanner(
                    content: const Text(
                      'Block အခြေအနေကို စစ်မရသေးပါ။ စာပို့မှုကို server က စစ်ဆေးပေးမည်ဖြစ်ပြီး ဖုန်းခေါ်ဆိုမှုကို ယာယီပိတ်ထားပါသည်။',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _checkingBlockStatus = true;
                            _blockStatusError = null;
                          });
                          _refreshBlockStatus();
                        },
                        child: const Text('ပြန်စမ်းရန်'),
                      ),
                    ],
                  ),
                Expanded(
                  child: StreamBuilder<QuerySnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('chats')
                        .doc(widget.chatId)
                        .collection('messages')
                        .orderBy('createdAt', descending: true)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'စာများ ဖတ်မရပါ။ ${snapshot.error}',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        );
                      }
                      if (!snapshot.hasData) {
                        return Center(
                          child: CircularProgressIndicator(color: colorYellow),
                        );
                      }
                      final messages = snapshot.data!.docs;

                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 16,
                        ),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final data =
                              messages[index].data() as Map<String, dynamic>;
                          final messageId = messages[index].id;
                          final isMe = data['senderId'] == currentUid;
                          final type = data['mediaType'];
                          final mediaUrl = data['mediaUrl'];
                          final reactions =
                              (data['reactions'] as Map<String, dynamic>?) ??
                              {};

                          return Align(
                            alignment: isMe
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: GestureDetector(
                              onLongPress: () {
                                _showMessageOptions(
                                  context,
                                  messageId,
                                  data['text'] ?? '',
                                );
                              },
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.of(context).size.width *
                                          0.75,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isMe ? myMessageColor : cardColor,
                                      borderRadius: BorderRadius.only(
                                        topLeft: const Radius.circular(16),
                                        topRight: const Radius.circular(16),
                                        bottomLeft: Radius.circular(
                                          isMe ? 16 : 4,
                                        ),
                                        bottomRight: Radius.circular(
                                          isMe ? 4 : 16,
                                        ),
                                      ),
                                      border: Border.all(
                                        color: isMe
                                            ? colorGreen.withOpacity(0.3)
                                            : Colors.white12,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (widget.isGroupChat &&
                                            !isMe &&
                                            data['senderName'] is String)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 4,
                                            ),
                                            child: Text(
                                              data['senderName'] as String,
                                              style: TextStyle(
                                                color: colorYellow,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        if (data['replyToText'] != null)
                                          Container(
                                            padding: const EdgeInsets.all(6),
                                            margin: const EdgeInsets.only(
                                              bottom: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.black26,
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border(
                                                left: BorderSide(
                                                  color: colorGreen,
                                                  width: 3,
                                                ),
                                              ),
                                            ),
                                            child: Text(
                                              data['replyToText'],
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: secondaryTextColor,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        if (type == 'image' && mediaUrl != null)
                                          GestureDetector(
                                            onTap: () {
                                              Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      FullScreenImage(
                                                        imageUrl: mediaUrl,
                                                      ),
                                                ),
                                              );
                                            },
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              child: Image.network(
                                                mediaUrl,
                                                width: 200,
                                                fit: BoxFit.cover,
                                              ),
                                            ),
                                          ),
                                        if (type == 'video' && mediaUrl != null)
                                          _VideoMessage(url: mediaUrl),
                                        if (type == 'audio' && mediaUrl != null)
                                          _AudioMessage(
                                            url: mediaUrl,
                                            color: colorYellow,
                                          ),
                                        if (data['text'] != null &&
                                            data['text'].toString().isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4.0,
                                            ),
                                            child: Text(
                                              data['text'],
                                              style: TextStyle(
                                                color: textColor,
                                                fontSize: 14,
                                              ),
                                            ),
                                          ),
                                        if (isMe)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: Text(
                                              data['seen'] == true
                                                  ? 'Seen'
                                                  : 'Delivered',
                                              style: TextStyle(
                                                color: secondaryTextColor,
                                                fontSize: 10,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (reactions.isNotEmpty)
                                    Positioned(
                                      bottom: 0,
                                      right: isMe ? null : 0,
                                      left: isMe ? 0 : null,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF1E1E1E),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          border: Border.all(
                                            color: Colors.black54,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: reactions.values.map((
                                            emoji,
                                          ) {
                                            return Text(
                                              emoji,
                                              style: const TextStyle(
                                                fontSize: 12,
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                if (_isUploading)
                  LinearProgressIndicator(
                    color: colorYellow,
                    backgroundColor: cardColor,
                  ),

                if (_replyToMessageId != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    color: cardColor,
                    child: Row(
                      children: [
                        Icon(Icons.reply, color: secondaryTextColor, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _replyToText ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: secondaryTextColor),
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.close,
                            color: secondaryTextColor,
                            size: 20,
                          ),
                          onPressed: () {
                            setState(() {
                              _replyToMessageId = null;
                              _replyToText = null;
                            });
                          },
                        ),
                      ],
                    ),
                  ),

                SafeArea(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    color: cardColor,
                    child: Row(
                      children: [
                        PopupMenuButton<String>(
                          icon: Icon(Icons.attach_file, color: colorYellow),
                          onSelected: (value) {
                            if (value == 'image' || value == 'video') {
                              _pickMedia(value);
                            }
                          },
                          color: cardColor,
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'image',
                              child: Text(
                                'ဓာတ်ပုံ',
                                style: TextStyle(color: textColor),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'video',
                              child: Text(
                                'ဗီဒီယို (၃ မိနစ်)',
                                style: TextStyle(color: textColor),
                              ),
                            ),
                          ],
                        ),
                        Expanded(
                          child: TextField(
                            controller: _messageController,
                            style: TextStyle(color: textColor, fontSize: 15),
                            minLines: 1,
                            maxLines: 5,
                            onChanged: _onTextChanged,
                            decoration: InputDecoration(
                              hintText: 'မက်ဆေ့ချ် ရေးပါ...',
                              hintStyle: TextStyle(
                                color: secondaryTextColor.withValues(
                                  alpha: 0.75,
                                ),
                              ),
                              filled: true,
                              fillColor: bgColor,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(24),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (_messageController.text.trim().isEmpty)
                          GestureDetector(
                            onLongPress: _startRecording,
                            onLongPressUp: _stopRecording,
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _isRecording ? colorRed : colorYellow,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                _isRecording ? Icons.mic : Icons.mic_none,
                                color: Colors.black,
                              ),
                            ),
                          )
                        else
                          IconButton.filled(
                            style: IconButton.styleFrom(
                              backgroundColor: colorRed,
                            ),
                            onPressed: () =>
                                _sendMessage(text: _messageController.text),
                            icon: const Icon(
                              Icons.send_rounded,
                              color: Colors.white,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

// ==========================================
// Agora Call UI
// ==========================================
class AgoraCallScreen extends StatefulWidget {
  final String chatId;
  final String otherUid;
  final String callId;
  final String channelName;
  final bool isVideo;
  final String otherUserName;

  const AgoraCallScreen({
    super.key,
    required this.chatId,
    required this.otherUid,
    required this.callId,
    required this.channelName,
    required this.isVideo,
    required this.otherUserName,
  });

  @override
  State<AgoraCallScreen> createState() => _AgoraCallScreenState();
}

class _AgoraCallScreenState extends State<AgoraCallScreen> {
  final DmService _dmService = DmService();
  RtcEngine? _engine;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _callSubscription;
  bool _isJoined = false;
  int? _remoteUid;
  bool _isMuted = false;
  bool _isCameraOff = false;
  bool _isEnding = false;
  bool _setupFailed = false;
  bool _checkingBlockStatus = false;
  String? _errorMessage;
  Timer? _blockCheckTimer;

  @override
  void initState() {
    super.initState();
    _watchCallStatus();
    _checkBlockStatus();
    _blockCheckTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _checkBlockStatus(),
    );
    _initAgora();
  }

  Future<void> _checkBlockStatus() async {
    if (_checkingBlockStatus || _isEnding) return;
    _checkingBlockStatus = true;
    try {
      final isBlocked = await _dmService.isChatBlocked(widget.chatId);
      if (!mounted || _isEnding) return;
      if (isBlocked) {
        setState(() {
          _errorMessage = 'Block အခြေအနေကြောင့် call ကို အဆုံးသတ်လိုက်ပါပြီ။';
        });
        await _endCall();
      }
    } catch (error) {
      if (!mounted || _isEnding) return;
      setState(() {
        _errorMessage = 'Block အခြေအနေ စစ်မရပါ။ Call ကို အဆုံးသတ်လိုက်ပါပြီ။';
      });
      debugPrint('Call block status check failed: $error');
      await _endCall();
    } finally {
      _checkingBlockStatus = false;
    }
  }

  void _watchCallStatus() {
    _callSubscription = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .snapshots()
        .listen(
          (snapshot) {
            final activeCall = snapshot.data()?['activeCall'];
            if (_setupFailed ||
                activeCall is! Map ||
                activeCall['callId'] != widget.callId ||
                !['rejected', 'ended'].contains(activeCall['status'])) {
              return;
            }

            _isEnding = true;
            if (mounted) Navigator.of(context).pop();
          },
          onError: (Object error) {
            debugPrint('Call status listener failed: $error');
          },
        );
  }

  Future<void> _initAgora() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        throw StateError('အကောင့်ဝင်ပြီးမှ call လုပ်နိုင်ပါသည်။');
      }
      if (backendBaseUrl.isEmpty) {
        throw StateError(
          'ဖုန်းခေါ်ဆိုမှု backend URL မသတ်မှတ်ရသေးပါ။ '
          'SUKACHAT_BACKEND_URL ကို သတ်မှတ်ပြီး app ကို ပြန်ဖွင့်ပါ။',
        );
      }

      final idToken = await user.getIdToken();
      final baseUrl = backendBaseUrl.replaceFirst(RegExp(r'/$'), '');

      final response = await http
          .post(
            Uri.parse('$baseUrl/api/agora-token'),
            headers: {
              'Authorization': 'Bearer $idToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'chatId': widget.chatId,
              'callId': widget.callId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final responseData = jsonDecode(response.body);
      if (response.statusCode != 200) {
        final message = responseData is Map<String, dynamic>
            ? responseData['error']?.toString()
            : null;
        throw StateError(message ?? 'Agora token ရယူ၍ မရပါ။');
      }

      if (!mounted || _isEnding) return;
      if (responseData is! Map<String, dynamic> ||
          responseData['appId'] is! String ||
          (responseData['appId'] as String).isEmpty ||
          responseData['token'] is! String ||
          (responseData['token'] as String).isEmpty ||
          responseData['uid'] is! num ||
          responseData['channelName'] != widget.channelName) {
        throw const FormatException('Agora token response မမှန်ကန်ပါ။');
      }

      final agoraToken = responseData['token'] as String;
      final localUid = (responseData['uid'] as num).toInt();
      final appId = responseData['appId'] as String;

      final engine = createAgoraRtcEngine();
      _engine = engine;

      await engine.initialize(
        RtcEngineContext(
          appId: appId,
          channelProfile: ChannelProfileType.channelProfileCommunication,
        ),
      );

      engine.registerEventHandler(
        RtcEngineEventHandler(
          onJoinChannelSuccess: (connection, elapsed) {
            if (mounted) setState(() => _isJoined = true);
          },
          onUserJoined: (connection, remoteUid, elapsed) {
            if (mounted) setState(() => _remoteUid = remoteUid);
            unawaited(_setCallStatus('connected'));
          },
          onUserOffline: (connection, remoteUid, reason) {
            if (mounted) setState(() => _remoteUid = null);
          },
        ),
      );

      await engine.enableAudio();

      if (widget.isVideo) {
        await engine.enableVideo();
        await engine.startPreview();
      }

      await engine.joinChannel(
        token: agoraToken,
        channelId: widget.channelName,
        uid: localUid,
        options: ChannelMediaOptions(
          channelProfile: ChannelProfileType.channelProfileCommunication,
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishMicrophoneTrack: true,
          publishCameraTrack: widget.isVideo,
          autoSubscribeAudio: true,
          autoSubscribeVideo: widget.isVideo,
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('Agora call setup failed: $error\n$stackTrace');
      _setupFailed = true;
      await _setCallStatus('ended');
      if (mounted) {
        setState(() {
          _errorMessage = error.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  void dispose() {
    _blockCheckTimer?.cancel();
    _callSubscription?.cancel();
    unawaited(_releaseEngine());
    super.dispose();
  }

  Future<void> _releaseEngine() async {
    final engine = _engine;
    if (engine == null) return;
    try {
      await engine.leaveChannel();
      await engine.release();
    } catch (error) {
      debugPrint('Agora engine cleanup failed: $error');
    }
  }

  Future<void> _setCallStatus(String status) async {
    final chatRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId);
    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final snapshot = await transaction.get(chatRef);
        final activeCall = snapshot.data()?['activeCall'];
        if (activeCall is Map &&
            activeCall['callId'] == widget.callId &&
            _canTransitionCallStatus(activeCall['status'], status)) {
          transaction.update(chatRef, {'activeCall.status': status});
        }
      });
    } catch (error) {
      debugPrint('Unable to update call status: $error');
    }
  }

  Future<void> _endCall() async {
    if (_isEnding) return;
    _isEnding = true;
    try {
      await _setCallStatus('ended');
    } catch (error) {
      debugPrint('Unable to update call status: $error');
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _toggleMute() async {
    final engine = _engine;
    if (engine == null) return;
    final muted = !_isMuted;
    try {
      await engine.muteLocalAudioStream(muted);
      if (mounted) setState(() => _isMuted = muted);
    } catch (error) {
      debugPrint('Unable to toggle microphone: $error');
    }
  }

  Future<void> _toggleCamera() async {
    final engine = _engine;
    if (engine == null) return;
    final cameraOff = !_isCameraOff;
    try {
      await engine.muteLocalVideoStream(cameraOff);
      if (mounted) setState(() => _isCameraOff = cameraOff);
    } catch (error) {
      debugPrint('Unable to toggle camera: $error');
    }
  }

  Future<void> _switchCamera() async {
    final engine = _engine;
    if (engine == null || !widget.isVideo) return;
    try {
      await engine.switchCamera();
    } catch (error) {
      debugPrint('Unable to switch camera: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final engine = _engine;
    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && !_isEnding) {
          _isEnding = true;
          unawaited(_setCallStatus('ended'));
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              if (_errorMessage != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                )
              else if (widget.isVideo && _remoteUid != null && engine != null)
                Center(
                  child: AgoraVideoView(
                    controller: VideoViewController.remote(
                      rtcEngine: engine,
                      canvas: VideoCanvas(uid: _remoteUid),
                      connection: RtcConnection(channelId: widget.channelName),
                    ),
                  ),
                )
              else
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        widget.isVideo ? Icons.videocam : Icons.person,
                        size: 100,
                        color: Colors.white54,
                      ),
                      const SizedBox(height: 20),
                      Text(
                        _isJoined
                            ? '${widget.otherUserName} ကို စောင့်ဆိုင်းနေသည်...'
                            : '${widget.otherUserName} ထံ ချိတ်ဆက်နေသည်...',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              if (widget.isVideo &&
                  _isJoined &&
                  !_isCameraOff &&
                  engine != null)
                Positioned(
                  top: 20,
                  right: 20,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 100,
                      height: 150,
                      child: AgoraVideoView(
                        controller: VideoViewController(
                          rtcEngine: engine,
                          canvas: const VideoCanvas(uid: 0),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                bottom: 40,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    FloatingActionButton(
                      heroTag: 'mute',
                      backgroundColor: _isMuted ? appRed : Colors.white24,
                      onPressed: _toggleMute,
                      child: Icon(
                        _isMuted ? Icons.mic_off : Icons.mic,
                        color: Colors.white,
                      ),
                    ),
                    FloatingActionButton(
                      heroTag: 'end',
                      backgroundColor: appRed,
                      onPressed: _endCall,
                      child: const Icon(Icons.call_end, color: Colors.white),
                    ),
                    if (widget.isVideo) ...[
                      FloatingActionButton(
                        heroTag: 'camera',
                        backgroundColor: _isCameraOff ? appRed : Colors.white24,
                        onPressed: _toggleCamera,
                        child: Icon(
                          _isCameraOff ? Icons.videocam_off : Icons.videocam,
                          color: Colors.white,
                        ),
                      ),
                      FloatingActionButton(
                        heroTag: 'switch_camera',
                        backgroundColor: Colors.white24,
                        onPressed: _switchCamera,
                        child: const Icon(
                          Icons.flip_camera_ios,
                          color: Colors.white,
                        ),
                      ),
                    ],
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

// ==========================================
// ပုံကို အပြည့်အဝ ချဲ့ကြည့်ဖို့ မျက်နှာပြင်
// ==========================================
class FullScreenImage extends StatelessWidget {
  final String imageUrl;
  const FullScreenImage({super.key, required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Center(
        child: InteractiveViewer(
          panEnabled: true,
          minScale: 0.5,
          maxScale: 4.0,
          child: Image.network(imageUrl),
        ),
      ),
    );
  }
}

// ---- ဗီဒီယို ဖွင့်ပြရန် Widget ----
class _VideoMessage extends StatefulWidget {
  final String url;
  const _VideoMessage({required this.url});

  @override
  State<_VideoMessage> createState() => _VideoMessageState();
}

class _VideoMessageState extends State<_VideoMessage> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url))
      ..initialize().then((_) {
        setState(() => _isInitialized = true);
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized) {
      return const SizedBox(
        width: 200,
        height: 120,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return SizedBox(
      width: 220,
      child: AspectRatio(
        aspectRatio: _controller.value.aspectRatio,
        child: Stack(
          alignment: Alignment.center,
          children: [
            VideoPlayer(_controller),
            IconButton(
              icon: Icon(
                _controller.value.isPlaying
                    ? Icons.pause_circle
                    : Icons.play_circle,
                size: 48,
                color: Colors.white,
              ),
              onPressed: () {
                setState(() {
                  _controller.value.isPlaying
                      ? _controller.pause()
                      : _controller.play();
                });
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---- အသံဖိုင် ဖွင့်ပြရန် Widget ----
class _AudioMessage extends StatefulWidget {
  final String url;
  final Color color;
  const _AudioMessage({required this.url, required this.color});

  @override
  State<_AudioMessage> createState() => _AudioMessageState();
}

class _AudioMessageState extends State<_AudioMessage> {
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool _isPlaying = false;
  bool _isLoading = false;

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  void _togglePlay() async {
    if (_isPlaying) {
      await _audioPlayer.pause();
      setState(() => _isPlaying = false);
      return;
    }

    setState(() => _isLoading = true);

    try {
      if (_audioPlayer.duration == null) {
        await _audioPlayer.setUrl(widget.url);
      }
      await _audioPlayer.play();
      setState(() => _isPlaying = true);
    } catch (e) {
      debugPrint('Audio error: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 150,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_isLoading)
            SizedBox(
              width: 36,
              height: 36,
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.color,
                ),
              ),
            )
          else
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: Icon(
                _isPlaying
                    ? Icons.pause_circle_filled
                    : Icons.play_circle_filled,
                color: widget.color,
                size: 32,
              ),
              onPressed: _togglePlay,
            ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'အသံဖိုင်',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
