import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _nameController = TextEditingController();
  final _priceController = TextEditingController();
  final _descController = TextEditingController();
  bool _isLoading = false;

  Future<void> _submitProduct() async {
    if (_nameController.text.isEmpty || _priceController.text.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception("အကောင့်ဝင်ထားဖို့ လိုပါတယ်");

      // 🔥 Firestore ထဲကို ဒေတာ သိမ်းခြင်း
      await FirebaseFirestore.instance.collection('products').add({
        'name': _nameController.text.trim(),
        'price': double.tryParse(_priceController.text.trim()) ?? 0,
        'description': _descController.text.trim(),
        'sellerId': user.uid, // ဒါလေး မဖြစ်မနေ ပါရပါမယ်
        'sellerName': user.email ?? 'အမည်မသိ',
        'createdAt': FieldValue.serverTimestamp(),
        'image': '', // ပုံတင်ချင်ရင် နောက်မှ ထပ်ထည့်ပါ
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ပစ္စည်း တင်ခြင်း အောင်မြင်ပါသည်')),
        );
        Navigator.pop(context); // ပင်မစာမျက်နှာကို ပြန်သွားရန်
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('အမှား- $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ပစ္စည်း တင်ရန်')),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: 'ပစ္စည်းအမည်'),
            ),
            TextField(
              controller: _priceController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'ဈေးနှုန်း'),
            ),
            TextField(
              controller: _descController,
              decoration: const InputDecoration(labelText: 'ဖော်ပြချက်'),
            ),
            const SizedBox(height: 20),
            _isLoading
                ? const CircularProgressIndicator()
                : ElevatedButton(
                    onPressed: _submitProduct,
                    child: const Text('တင်မည်'),
                  ),
          ],
        ),
      ),
    );
  }
}