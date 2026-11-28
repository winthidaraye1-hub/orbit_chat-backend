import 'dart:async';
import 'dart:io';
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

const String sukaChatBackendUrl = String.fromEnvironment(
  'SUKACHAT_BACKEND_URL',
  defaultValue: 'http://192.168.100.125:3000',
);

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

  const ChatScreen({
    super.key,
    required this.chatId,
    required this.otherUid,
    required this.otherUserName,
    required this.otherUserPhoto,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final String currentUid = FirebaseAuth.instance.currentUser!.uid;
  bool _isUploading = false;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _chatSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _otherUserSubscription;
  String? _handledIncomingCallId;

  // အသံဖမ်းခြင်းအတွက်
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  String? _recordPath;

  // Typing အတွက်
  bool _isOtherUserTyping = false;
  Timer? _typingTimer;

  // အရောင်သတ်မှတ်ချက်များ
  final Color colorYellow = const Color(0xFFFFC107);
  final Color colorGreen = const Color(0xFF34D399);
  final Color colorRed = const Color(0xFFFF5252);
  final Color bgColor = const Color(0xFF0B0D17);
  final Color cardColor = const Color(0xFF1E1E2C);
  final Color myMessageColor = const Color(
    0xFF2E4A3B,
  ); // ကိုယ်ပို့တဲ့စာအတွက် နောက်ခံအရောင်

  // Cloudinary အတွက်
  final String cloudinaryCloudName = 'bz0rtmxx';
  final String cloudinaryUploadPreset = 'sukachat_images';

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
    _listenForIncomingCalls();
    _markMessagesAsSeen();
    _listenToTypingStatus();
  }

  @override
  void dispose() {
    _chatSubscription?.cancel();
    _otherUserSubscription?.cancel();
    _typingTimer?.cancel();
    _messageController.dispose();
    _audioRecorder.dispose();
    _updateTypingStatus(false);
    super.dispose();
  }

  // ---- စာတွေကို ဖတ်ပြီးကြောင်း Update လုပ်တဲ့ Function ----
  Future<void> _markMessagesAsSeen() async {
    FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId)
        .collection('messages')
        .where('senderId', isNotEqualTo: currentUid)
        .where('seen', isEqualTo: false)
        .snapshots()
        .listen((snapshot) {
          if (snapshot.docs.isNotEmpty) {
            final batch = FirebaseFirestore.instance.batch();
            for (var doc in snapshot.docs) {
              batch.update(doc.reference, {'seen': true});
            }
            batch.commit();
          }
        });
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

    final chatRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(widget.chatId);
    final messageRef = chatRef.collection('messages').doc();

    String lastMsgText = text?.trim() ?? '';
    if (mediaType == 'image') lastMsgText = '📷 ဓာတ်ပုံ';
    if (mediaType == 'video') lastMsgText = '🎥 ဗီဒီယို';
    if (mediaType == 'audio') lastMsgText = '🎤 အသံဖိုင်';

    final messageData = {
      'senderId': currentUid,
      'text': text?.trim() ?? '',
      'mediaUrl': mediaUrl,
      'mediaType': mediaType,
      'seen': false,
      'createdAt': FieldValue.serverTimestamp(),
    };

    await messageRef.set(messageData);
    await chatRef.update({
      'lastMessage': lastMsgText,
      'lastSenderId': currentUid,
      'lastMessageAt': FieldValue.serverTimestamp(),
    });

    _messageController.clear();
    _updateTypingStatus(false);

    if (text != null && text.trim().isNotEmpty) {
      _sendNotificationToOther(widget.otherUid, text.trim());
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

  // ---- မီဒီယာ တင်ခြင်း (Cloudinary) ----
  Future<void> _uploadMediaToCloudinary(String filePath, String type) async {
    try {
      setState(() => _isUploading = true);
      File file = File(filePath);

      final uri = Uri.parse(
        'https://api.cloudinary.com/v1_1/$cloudinaryCloudName/auto/upload',
      );
      final request = http.MultipartRequest('POST', uri)
        ..fields['upload_preset'] = cloudinaryUploadPreset
        ..files.add(await http.MultipartFile.fromPath('file', file.path));

      final response = await request.send();
      final jsonMap = jsonDecode(await response.stream.bytesToString());

      if (response.statusCode == 200) {
        String url = jsonMap['secure_url'];
        await _sendMessage(mediaUrl: url, mediaType: type);
      } else {
        throw Exception('Upload failed: ${response.statusCode}');
      }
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
      await _uploadMediaToCloudinary(pickedFile.path, type);
    }
  }

  // ---- အသံဖမ်းခြင်း ----
  Future<void> _startRecording() async {
    try {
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
        await _uploadMediaToCloudinary(path, 'audio');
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
                'SukaChat user',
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
          'http://192.168.100.1:3000/api/send-notification',
        ), // သင့် IP ကို ထည့်ပါ
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'fcmToken': fcmToken,
          'title': FirebaseAuth.instance.currentUser?.displayName ?? 'SukaChat',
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
      backgroundColor: const Color(0xFF1E1E2C),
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
              const Divider(color: Colors.white12),
              ListTile(
                leading: const Icon(Icons.copy, color: Colors.white70),
                title: const Text(
                  'Copy',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: messageText));
                  Navigator.pop(context);
                  _showNotice('စာသားကို ကူးယူပြီးပါပြီ။', colorGreen);
                },
              ),
              ListTile(
                leading: const Icon(Icons.reply, color: Colors.white70),
                title: const Text(
                  'Reply',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _showNotice(
                    'Reply လုပ်ခြင်းကို မကြာမီ ထည့်ပါမည်။',
                    colorYellow,
                  );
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
              backgroundImage: widget.otherUserPhoto.isNotEmpty
                  ? NetworkImage(widget.otherUserPhoto)
                  : null,
              child: widget.otherUserPhoto.isEmpty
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
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (_isOtherUserTyping)
                    Text(
                      'စာရိုက်နေသည်...',
                      style: TextStyle(color: colorGreen, fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.call, color: colorYellow),
            onPressed: _startAudioCall,
          ),
          IconButton(
            icon: Icon(Icons.videocam, color: colorGreen),
            onPressed: _startVideoCall,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('chats')
                  .doc(widget.chatId)
                  .collection('messages')
                  .orderBy('createdAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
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
                    final data = messages[index].data() as Map<String, dynamic>;
                    final messageId = messages[index].id;
                    final isMe = data['senderId'] == currentUid;
                    final type = data['mediaType'];
                    final mediaUrl = data['mediaUrl'];
                    final reactions =
                        (data['reactions'] as Map<String, dynamic>?) ?? {};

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
                                    MediaQuery.of(context).size.width * 0.75,
                              ),
                              decoration: BoxDecoration(
                                color: isMe ? myMessageColor : cardColor,
                                borderRadius: BorderRadius.only(
                                  topLeft: const Radius.circular(16),
                                  topRight: const Radius.circular(16),
                                  bottomLeft: Radius.circular(isMe ? 16 : 4),
                                  bottomRight: Radius.circular(isMe ? 4 : 16),
                                ),
                                border: Border.all(
                                  color: isMe
                                      ? colorGreen.withOpacity(0.3)
                                      : Colors.white12,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (type == 'image' && mediaUrl != null)
                                    GestureDetector(
                                      onTap: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => FullScreenImage(
                                              imageUrl: mediaUrl,
                                            ),
                                          ),
                                        );
                                      },
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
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
                                      padding: const EdgeInsets.only(top: 4.0),
                                      child: Text(
                                        data['text'],
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  if (isMe)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        data['seen'] == true
                                            ? 'Seen'
                                            : 'Delivered',
                                        style: const TextStyle(
                                          color: Colors.white54,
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
                                    color: const Color(0xFF1E1E2C),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.black54),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: reactions.values.map((emoji) {
                                      return Text(
                                        emoji,
                                        style: const TextStyle(fontSize: 12),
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
          SafeArea(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                      const PopupMenuItem(
                        value: 'image',
                        child: Text(
                          'ဓာတ်ပုံ',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'video',
                        child: Text(
                          'ဗီဒီယို (၃ မိနစ်)',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                      minLines: 1,
                      maxLines: 5,
                      onChanged: _onTextChanged,
                      decoration: InputDecoration(
                        hintText: 'မက်ဆေ့ချ် ရေးပါ...',
                        hintStyle: const TextStyle(color: Colors.white38),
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
                      style: IconButton.styleFrom(backgroundColor: colorRed),
                      onPressed: () =>
                          _sendMessage(text: _messageController.text),
                      icon: const Icon(Icons.send_rounded, color: Colors.white),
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
  final String callId;
  final String channelName;
  final bool isVideo;
  final String otherUserName;

  const AgoraCallScreen({
    super.key,
    required this.chatId,
    required this.callId,
    required this.channelName,
    required this.isVideo,
    required this.otherUserName,
  });

  @override
  State<AgoraCallScreen> createState() => _AgoraCallScreenState();
}

class _AgoraCallScreenState extends State<AgoraCallScreen> {
  RtcEngine? _engine;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _callSubscription;
  bool _isJoined = false;
  int? _remoteUid;
  bool _isMuted = false;
  bool _isCameraOff = false;
  bool _isEnding = false;
  bool _setupFailed = false;
  int? _localUid;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _watchCallStatus();
    _initAgora();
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
      if (sukaChatBackendUrl.isEmpty) {
        throw StateError(
          'ဖုန်းခေါ်ဆိုမှု backend URL မသတ်မှတ်ရသေးပါ။ '
          'SUKACHAT_BACKEND_URL ကို သတ်မှတ်ပြီး app ကို ပြန်ဖွင့်ပါ။',
        );
      }

      final idToken = await user.getIdToken();
      final baseUrl = sukaChatBackendUrl.replaceFirst(RegExp(r'/$'), '');
      
      // ၁။ Token ကို Backend ဆီက တောင်းခြင်း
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
      
      if (responseData is! Map<String, dynamic> ||
          responseData['appId'] is! String ||
          (responseData['appId'] as String).isEmpty ||
          responseData['token'] is! String ||
          (responseData['token'] as String).isEmpty ||
          responseData['uid'] is! num ||
          responseData['channelName'] != widget.channelName) {
        throw const FormatException('Agora token response မမှန်ကန်ပါ။');
      }

      // ၂။ Data များကို ယူခြင်း
      final agoraToken = responseData['token'] as String;
      final localUid = (responseData['uid'] as num).toInt();
      final appId = responseData['appId'] as String;
      
      final engine = createAgoraRtcEngine();
      _engine = engine;
      
      // ၃။ Engine Initialize လုပ်ခြင်း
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
      _localUid = localUid;
      if (widget.isVideo) {
        await engine.enableVideo();
        await engine.startPreview();
      }
      
      // ၄။ Channel ထဲသို့ ဝင်ရောက်ခြင်း (Token ကို ဒီနေရာမှာ ထည့်ပါတယ်)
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
                          canvas: VideoCanvas(uid: _localUid),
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
                      backgroundColor: _isMuted ? Colors.red : Colors.white24,
                      onPressed: _toggleMute,
                      child: Icon(
                        _isMuted ? Icons.mic_off : Icons.mic,
                        color: Colors.white,
                      ),
                    ),
                    FloatingActionButton(
                      heroTag: 'end',
                      backgroundColor: Colors.red,
                      onPressed: _endCall,
                      child: const Icon(Icons.call_end, color: Colors.white),
                    ),
                    if (widget.isVideo) ...[
                      FloatingActionButton(
                        heroTag: 'camera',
                        backgroundColor: _isCameraOff
                            ? Colors.red
                            : Colors.white24,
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