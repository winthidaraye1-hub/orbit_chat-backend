import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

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

  // Chat ID ဖန်တီးခြင်း (UID နှစ်ခုကို အခြေခံပြီး တူညီတဲ့ ID ရအောင် လုပ်ခြင်း)
  String _chatIdFor(String firstUid, String secondUid) {
    final pair = [firstUid, secondUid]..sort();
    final source = '${pair[0].length}:${pair[0]}${pair[1].length}:${pair[1]}';
    return base64Url.encode(utf8.encode(source)).replaceAll('=', '');
  }

  // Chat အသစ်ဖွင့်ခြင်း သို့မဟုတ် ရှိပြီးသား Chat ကို ပြန်ရယူခြင်း
  Future<String> openOrCreateChat(String otherUid) async {
    final me = currentUid;
    if (otherUid == me)
      throw StateError('ကိုယ့်အကောင့်နဲ့ ကိုယ် chat မလုပ်နိုင်ပါ။');

    final ids = [me, otherUid]..sort();
    final chatId = _chatIdFor(me, otherUid);
    final chatRef = _firestore.collection('chats').doc(chatId);

    await _firestore.runTransaction((transaction) async {
      final existing = await transaction.get(chatRef);
      if (existing.exists) return;
      transaction.set(chatRef, {
        'participantIds': ids,
        'createdAt': FieldValue.serverTimestamp(),
      });
    });

    return chatId;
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

    final uid = currentUid;
    final chatRef = _firestore.collection('chats').doc(chatId);
    final messageRef = chatRef.collection('messages').doc();
    final batch = _firestore.batch();

    batch.set(messageRef, {
      'senderId': uid,
      'text': text,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.update(chatRef, {
      'lastMessage': text,
      'lastMessageAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  // မီဒီယာ (ပုံ/ဗီဒီယို) မက်ဆေ့ချ် ပို့ခြင်း
  // မီဒီယာ (ပုံ/ဗီဒီယို/အသံ) မက်ဆေ့ချ် ပို့ခြင်း
  Future<void> sendMediaMessage(
    String chatId,
    String mediaUrl,
    String mediaType,
  ) async {
    final uid = currentUid;
    final chatRef = _firestore.collection('chats').doc(chatId);
    final messageRef = chatRef.collection('messages').doc();
    final batch = _firestore.batch();

    String lastMsgText = '';
    if (mediaType == 'image') lastMsgText = '📷 ဓာတ်ပုံ';
    if (mediaType == 'video') lastMsgText = '🎥 ဗီဒီယို';
    if (mediaType == 'audio') lastMsgText = '🎤 အသံဖိုင်';

    batch.set(messageRef, {
      'senderId': uid,
      'text': '',
      'mediaUrl': mediaUrl,
      'mediaType': mediaType,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.update(chatRef, {
      'lastMessage': lastMsgText,
      'lastMessageAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }
}
