import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class ShopScreenPage extends StatefulWidget {
  const ShopScreenPage({super.key});

  @override
  State<ShopScreenPage> createState() => _ShopScreenPageState();
}

class _ShopScreenPageState extends State<ShopScreenPage> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'အားလုံး';
  bool _isLoading = true;
  String? _error;
  List<dynamic> _products = [];

  final List<String> _categories = [
    'အားလုံး',
    'အဝတ်အထည်',
    'အီလက်ထရောနစ်',
    'အိမ်သုံး',
    'အလှအပ',
    'အခြား',
  ];

  @override
  void initState() {
    super.initState();
    _fetchProducts();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // ====== Firestore မှ ပစ္စည်းစာရင်း ရယူခြင်း ======
  Future<void> _fetchProducts() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('products')
          .orderBy('createdAt', descending: true)
          .get();
          
      setState(() {
        _products = snapshot.docs.map((doc) => doc.data()).toList();
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'ပစ္စည်းများ ရယူရာတွင် မအောင်မြင်ပါ- $e';
        _isLoading = false;
      });
    }
  }

  // ====== ရှာဖွေမှု + အမျိုးအစား စစ်ထုတ်ခြင်း ======
  List<dynamic> get _filteredProducts {
    return _products.where((p) {
      final name = (p['name'] ?? p['title'] ?? '').toString().toLowerCase();
      final keyword = _searchController.text.toLowerCase();
      final matchesSearch = keyword.isEmpty || name.contains(keyword);
      final matchesCategory = _selectedCategory == 'အားလုံး' ||
          (p['category'] ?? '') == _selectedCategory;
      return matchesSearch && matchesCategory;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _fetchProducts,
          child: CustomScrollView(
            slivers: [
              // ====== App Bar ======
              SliverAppBar(
                floating: true,
                snap: true,
                elevation: 0,
                backgroundColor: theme.scaffoldBackgroundColor,
                title: const Text(
                  'ဈေးဆိုင်',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 22),
                ),
              ),

              // ====== ရှာဖွေမှု ဘား ======
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'ပစ္စည်းများ ရှာဖွေရန်...',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: theme.cardColor,
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),

              // ====== အမျိုးအစား ခလုတ်များ ======
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _categories.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final cat = _categories[index];
                      final selected = cat == _selectedCategory;
                      return ChoiceChip(
                        label: Text(cat),
                        selected: selected,
                        onSelected: (_) =>
                            setState(() => _selectedCategory = cat),
                        labelStyle: TextStyle(
                          color: selected ? Colors.white : null,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.normal,
                        ),
                        selectedColor: theme.colorScheme.primary,
                        backgroundColor: theme.cardColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide.none,
                        ),
                      );
                    },
                  ),
                ),
              ),

              const SliverToBoxAdapter(child: SizedBox(height: 12)),

              // ====== ပစ္စည်းစာရင်း / အခြေအနေများ ======
              if (_isLoading)
                const SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                SliverFillRemaining(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off,
                            size: 56, color: theme.disabledColor),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _fetchProducts,
                          child: const Text('ပြန်ကြိုးစားရန်'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_filteredProducts.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shopping_bag_outlined,
                            size: 56, color: theme.disabledColor),
                        const SizedBox(height: 12),
                        const Text('ပစ္စည်း မတွေ့ပါ'),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 14,
                      childAspectRatio: 0.72,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final product = _filteredProducts[index];
                        return _ProductCard(
                          product: product,
                          onTap: () => _onProductTap(product),
                        );
                      },
                      childCount: _filteredProducts.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),

      // ====== "ပစ္စည်းတင်ရန်" Floating Action Button ======
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          // ပစ္စည်းတင်တဲ့ စာမျက်နှာကို ခေါ်သွားပါ
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AddProductScreen()),
          );
          // ပြန်လာရင် စာရင်းကို refresh လုပ်ပါ
          _fetchProducts();
        },
        icon: const Icon(Icons.add),
        label: const Text('ပစ္စည်းတင်ရန်'),
      ),
    );
  }

  void _onProductTap(dynamic product) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _ProductDetailPage(product: product),
      ),
    );
  }
}

// ================== ပစ္စည်း ကတ် (Product Card) ==================
class _ProductCard extends StatelessWidget {
  final dynamic product;
  final VoidCallback onTap;

  const _ProductCard({required this.product, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = (product['image'] ?? product['imageUrl'] ?? '').toString();
    final name =
        (product['name'] ?? product['title'] ?? 'အမည်မသိပစ္စည်း').toString();
    final price = product['price'] ?? 0;
    final seller = (product['sellerName'] ?? product['seller_name'] ?? '')
        .toString();

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: theme.cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  imageUrl.isNotEmpty
                      ? Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _imagePlaceholder(theme),
                        )
                      : _imagePlaceholder(theme),
                  if ((product['category'] ?? '').toString().isNotEmpty)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.55),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          product['category'].toString(),
                          style: const TextStyle(
                              color: Colors.white, fontSize: 10),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    if (seller.isNotEmpty)
                      Text(
                        seller,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.disabledColor,
                        ),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '$price ကျပ်',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        Icon(Icons.favorite_border,
                            size: 18, color: theme.disabledColor),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _imagePlaceholder(ThemeData theme) {
    return Container(
      color: theme.disabledColor.withOpacity(0.1),
      child: Icon(Icons.image_outlined,
          size: 40, color: theme.disabledColor),
    );
  }
}

// ================== ပစ္စည်းအသေးစိတ် စာမျက်နှာ ==================
class _ProductDetailPage extends StatelessWidget {
  final dynamic product;

  const _ProductDetailPage({required this.product});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = (product['image'] ?? product['imageUrl'] ?? '').toString();
    final name =
        (product['name'] ?? product['title'] ?? 'အမည်မသိပစ္စည်း').toString();
    final price = product['price'] ?? 0;
    final description = (product['description'] ?? 'ဖော်ပြချက် မရှိပါ').toString();
    final seller = (product['sellerName'] ?? product['seller_name'] ?? '')
        .toString();

    return Scaffold(
      appBar: AppBar(title: const Text('ပစ္စည်းအသေးစိတ်')),
      body: ListView(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: imageUrl.isNotEmpty
                ? Image.network(imageUrl, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                          color: theme.disabledColor.withOpacity(0.1),
                          child: Icon(Icons.image_outlined,
                              size: 60, color: theme.disabledColor),
                        ))
                : Container(
                    color: theme.disabledColor.withOpacity(0.1),
                    child: Icon(Icons.image_outlined,
                        size: 60, color: theme.disabledColor),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('$price ကျပ်',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary)),
                if (seller.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.storefront,
                          size: 16, color: theme.disabledColor),
                      const SizedBox(width: 4),
                      Text(seller,
                          style: TextStyle(color: theme.disabledColor)),
                    ],
                  ),
                ],
                const Divider(height: 32),
                const Text('ဖော်ပြချက်',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text(description, style: const TextStyle(height: 1.5)),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('ဆက်သွယ်ရန်'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text('စျေးခြင်းထဲ ထည့်ရန် ချိတ်ဆက်ရန် လိုအပ်ပါသည်')),
                    );
                  },
                  icon: const Icon(Icons.shopping_cart_outlined),
                  label: const Text('စျေးခြင်းထဲထည့်'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ================== ပစ္စည်းတင်သည့် စာမျက်နှာ (Add Product) ==================
class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _nameController = TextEditingController();
  final _priceController = TextEditingController();
  final _descController = TextEditingController();
  final _imageController = TextEditingController();
  
  String _selectedCategory = 'အခြား';
  bool _isLoading = false;

  final List<String> _categories = [
    'အဝတ်အထည်',
    'အီလက်ထရောနစ်',
    'အိမ်သုံး',
    'အလှအပ',
    'အခြား',
  ];

  Future<void> _submitProduct() async {
    if (_nameController.text.isEmpty || _priceController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('အမည်နှင့် ဈေးနှုန်း ဖြည့်ပါ')),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception("အကောင့်ဝင်ထားဖို့ လိုပါတယ်");

      // Firestore ထဲသို့ ဒေတာသိမ်းခြင်း
      await FirebaseFirestore.instance.collection('products').add({
        'name': _nameController.text.trim(),
        'price': double.tryParse(_priceController.text.trim()) ?? 0,
        'description': _descController.text.trim(),
        'category': _selectedCategory,
        'image': _imageController.text.trim(), // ပုံ Link ထည့်ရန်
        'sellerId': user.uid,
        'sellerName': user.email ?? 'အမည်မသိ',
        'createdAt': FieldValue.serverTimestamp(),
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
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'ပစ္စည်းအမည်',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _priceController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'ဈေးနှုန်း (ကျပ်)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _selectedCategory,
            decoration: const InputDecoration(
              labelText: 'အမျိုးအစား',
              border: OutlineInputBorder(),
            ),
            items: _categories.map((cat) {
              return DropdownMenuItem(value: cat, child: Text(cat));
            }).toList(),
            onChanged: (val) {
              if (val != null) setState(() => _selectedCategory = val);
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _imageController,
            decoration: const InputDecoration(
              labelText: 'ပုံ Link (URL)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _descController,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'ဖော်ပြချက်',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          _isLoading
              ? const Center(child: CircularProgressIndicator())
              : ElevatedButton(
                  onPressed: _submitProduct,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: const Text('တင်မည်', style: TextStyle(fontSize: 16)),
                ),
        ],
      ),
    );
  }
}