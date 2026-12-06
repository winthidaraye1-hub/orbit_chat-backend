import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'block_service.dart';
import 'app_theme.dart';

class _BlockedUser {
  const _BlockedUser({
    required this.userId,
    required this.displayName,
    required this.photoUrl,
  });

  final String userId;
  final String displayName;
  final String photoUrl;
}

class BlockedUsersPage extends StatefulWidget {
  const BlockedUsersPage({super.key});

  @override
  State<BlockedUsersPage> createState() => _BlockedUsersPageState();
}

class _BlockedUsersPageState extends State<BlockedUsersPage> {
  late Future<List<_BlockedUser>> _usersFuture;
  final Set<String> _unblocking = {};

  @override
  void initState() {
    super.initState();
    _usersFuture = _loadUsers();
  }

  Future<List<_BlockedUser>> _loadUsers() async {
    final overview = await BlockService.load();
    final ids = overview.blocked.toSet().toList();
    final profiles = <String, _BlockedUser>{};
    final collection = FirebaseFirestore.instance.collection('publicProfiles');

    for (var start = 0; start < ids.length; start += 30) {
      final end = start + 30 < ids.length ? start + 30 : ids.length;
      final snapshot = await collection
          .where(FieldPath.documentId, whereIn: ids.sublist(start, end))
          .get();
      for (final doc in snapshot.docs) {
        final data = doc.data();
        profiles[doc.id] = _BlockedUser(
          userId: doc.id,
          displayName: (data['displayName'] ?? 'BoAungDin User').toString(),
          photoUrl: (data['photoUrl'] ?? '').toString(),
        );
      }
    }

    return [
      for (final id in ids)
        if (profiles[id] != null) profiles[id]!,
    ];
  }

  Future<void> _unblock(_BlockedUser user) async {
    setState(() => _unblocking.add(user.userId));
    try {
      await BlockService.unblock(user.userId);
      if (!mounted) return;
      setState(() {
        _unblocking.remove(user.userId);
        _usersFuture = _loadUsers();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${user.displayName} ကို Block ဖြုတ်ပြီးပါပြီ။')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _unblocking.remove(user.userId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Block ဖြုတ်မရပါ: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked Users')),
      body: FutureBuilder<List<_BlockedUser>>(
        future: _usersFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Block စာရင်း ဖတ်မရပါ။'),
                  TextButton(
                    onPressed: () =>
                        setState(() => _usersFuture = _loadUsers()),
                    child: const Text('ပြန်စမ်းရန်'),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: appYellow),
            );
          }
          final users = snapshot.data!;
          if (users.isEmpty) {
            return const Center(child: Text('Block လုပ်ထားသူ မရှိသေးပါ။'));
          }
          return ListView.separated(
            itemCount: users.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final user = users[index];
              final initial = user.displayName.trim().isEmpty
                  ? 'S'
                  : String.fromCharCode(
                      user.displayName.trim().runes.first,
                    ).toUpperCase();
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage: user.photoUrl.isEmpty
                      ? null
                      : NetworkImage(user.photoUrl),
                  child: user.photoUrl.isEmpty ? Text(initial) : null,
                ),
                title: Text(user.displayName),
                trailing: TextButton(
                  onPressed: _unblocking.contains(user.userId)
                      ? null
                      : () => _unblock(user),
                  child: _unblocking.contains(user.userId)
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Unblock'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
