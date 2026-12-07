import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';

// ====== သင့် Render Backend URL ကို ဒီမှာ ထည့်ပါ ======
const String backendBaseUrl = 'https://sukachat-backend.onrender.com'; 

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

  // အမျိုးအစားများ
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

  // Backend (Render) မှ ပစ္စည်းစာရင်း ရယူခြင်း
  Future<void> _fetchProducts() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      // မှတ်ချက် - သင့် Backend မှာ /api/products ဆိုတဲ့ route ရှိဖို့ လိုပါတယ်
      final response = await http.get(Uri.parse('$backendBaseUrl/api/products'));
      
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() {
          _products = data is List ? data : (data['products'] ?? []);
          _isLoading = false;
        });
      } else {
        throw Exception('Server မှ ဒေတာပြန်မပေးပါ (${response.statusCode})');
      }
    } catch (e) {
      setState(() {
        _error = 'ပစ္စည်းများ ရယူရာတွင် မအောင်မြင်ပါ- $e';
        _isLoading = false;
      });
    }
  }

  // ရှာဖွေမှု + အမျိုးအစား စစ်ထုတ်ခြင်း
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
              // App Bar
              SliverAppBar(
                floating: true,
                snap: true,
                elevation: 0,
                backgroundColor: theme.scaffoldBackgroundColor,
                title: Text(
                  'ဈေးဆိုင်',
                  style: TextStyle(
                    fontWeight: FontWeight.bold, 
                    fontSize: 22,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                actions: [
                  IconButton(
                    icon: Icon(Icons.shopping_cart_outlined, color: theme.colorScheme.onSurface),
                    onPressed: () {
                      // Cart page သို့ သွားရန် (နောက်မှ ထပ်ထည့်နိုင်ပါတယ်)
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ),

              // ရှာဖွေမှု ဘား
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'ပစ္စည်းများ ရှာဖွေရန်...',
                      hintStyle: TextStyle(color: theme.colorScheme.onSurfaceVariant),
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
                      fillColor: theme.colorScheme.surfaceContainerHighest,
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),

              // အမျိုးအစား ခလုတ်များ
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
                          color: selected ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                        ),
                        selectedColor: theme.colorScheme.primary,
                        backgroundColor: theme.colorScheme.surfaceContainerHighest,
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

              // ပစ္စည်းစာရင်း / အခြေအနေများ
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
                        Icon(Icons.cloud_off, size: 56, color: theme.disabledColor),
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
                        Icon(Icons.shopping_bag_outlined, size: 56, color: theme.disabledColor),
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
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      childAspectRatio: 0.68, // Card အချိုးအစား
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final product = _filteredProducts[index];
                        return _ModernProductCard(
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

      // "ပစ္စည်းတင်ရန်" Floating Action Button
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AddProductScreen()),
          );
          _fetchProducts(); // ပြန်လာရင် Refresh လုပ်မယ်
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

// ================== ခေတ်မီ ပစ္စည်းကတ် (Modern Product Card) ==================
class _ModernProductCard extends StatelessWidget {
  final dynamic product;
  final VoidCallback onTap;

  const _ModernProductCard({required this.product, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = (product['image'] ?? product['imageUrl'] ?? '').toString();
    final name = (product['name'] ?? product['title'] ?? 'အမည်မသိပစ္စည်း').toString();
    final price = product['price'] ?? 0;
    final seller = (product['sellerName'] ?? product['seller_name'] ?? '').toString();

    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 2,
      shadowColor: Colors.black26,
      color: theme.cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 6,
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
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.6),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          product['category'].toString(),
                          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              flex: 4,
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
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    if (seller.isNotEmpty)
                      Row(
                        children: [
                          Icon(Icons.storefront, size: 12, color: theme.disabledColor),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              seller,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: theme.disabledColor),
                            ),
                          ),
                        ],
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
                              fontSize: 15,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        Icon(Icons.favorite_border, size: 18, color: theme.disabledColor),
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
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(Icons.image_not_supported_outlined, size: 40, color: theme.disabledColor),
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
    final name = (product['name'] ?? product['title'] ?? 'အမည်မသိပစ္စည်း').toString();
    final price = product['price'] ?? 0;
    final description = (product['description'] ?? 'ဖော်ပြချက် မရှိပါ').toString();
    final seller = (product['sellerName'] ?? product['seller_name'] ?? '').toString();

    return Scaffold(
      appBar: AppBar(
        title: const Text('ပစ္စည်းအသေးစိတ်'),
        actions: [
          IconButton(onPressed: () {}, icon: const Icon(Icons.share_outlined)),
        ],
      ),
      body: ListView(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: imageUrl.isNotEmpty
                ? Image.network(imageUrl, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Icon(Icons.image_not_supported_outlined, size: 60, color: theme.disabledColor),
                        ))
                : Container(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: Icon(Icons.image_not_supported_outlined, size: 60, color: theme.disabledColor),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('$price ကျပ်',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: theme.colorScheme.primary)),
                const SizedBox(height: 12),
                if (seller.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: theme.colorScheme.primary,
                          child: Text(seller[0].toUpperCase(), style: TextStyle(color: theme.colorScheme.onPrimary)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(seller, style: const TextStyle(fontWeight: FontWeight.bold)),
                              Text('ရောင်းချသူ', style: TextStyle(fontSize: 12, color: theme.disabledColor)),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () {},
                          child: const Text('ဆက်သွယ်ရန်'),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 32),
                const Text('ဖော်ပြချက်', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 8),
                Text(description, style: const TextStyle(height: 1.5, fontSize: 15)),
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
                child: FilledButton.icon(
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('စျေးခြင်းထဲ ထည့်ရန် ချိတ်ဆက်ရန် လိုအပ်ပါသည်')),
                    );
                  },
                  icon: const Icon(Icons.shopping_cart_outlined),
                  label: const Text('စျေးခြင်းထဲထည့်'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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

// ================== ပစ္စည်းတင်သည့် စာမျက်နှာ (R2 Upload ပါဝင်) ==================
class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _nameController = TextEditingController();
  final _priceController = TextEditingController();
  final _descController = TextEditingController();
  
  String _selectedCategory = 'အခြား';
  bool _isLoading = false;
  File? _pickedImage;

  final List<String> _categories = [
    'အဝတ်အထည်',
    'အီလက်ထရောနစ်',
    'အိမ်သုံး',
    'အလှအပ',
    'အခြား',
  ];

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _descController.dispose();
    super.dispose();
  }

  // ဖုန်းထဲမှ ပုံရွေးချယ်ခြင်း
  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (pickedFile != null) {
      setState(() {
        _pickedImage = File(pickedFile.path);
      });
    }
  }

  // Flutter -> Render -> Cloudflare R2.
  // ဖုန်းက R2 ကို တိုက်ရိုက် HTTPS ချိတ်ဆက်စရာမလိုတော့ပါ။
  Future<String?> _uploadImageToR2(File imageFile) async {
    var currentStep = 'စတင်ခြင်း';

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) {
        throw Exception('အကောင့်ဝင်ထားဖို့ လိုပါတယ်။');
      }

      currentStep = 'ပုံဖိုင်စစ်ဆေးခြင်း';
      if (!await imageFile.exists()) {
        throw Exception('ရွေးထားသော ပုံဖိုင်ကို မတွေ့ပါ။');
      }

      final fileBytes = await imageFile.readAsBytes();
      if (fileBytes.isEmpty) {
        throw Exception('ပုံဖိုင်သည် ဗလာဖြစ်နေပါသည်။');
      }

      final contentType = lookupMimeType(
            imageFile.path,
            headerBytes: fileBytes.take(32).toList(),
          ) ??
          'application/octet-stream';

      const allowedTypes = {
        'image/jpeg',
        'image/png',
        'image/webp',
      };
      if (!allowedTypes.contains(contentType)) {
        throw Exception('JPEG, PNG သို့မဟုတ် WebP ပုံသာ တင်နိုင်ပါသည်။');
      }

      // Backend policy ထဲတွင် product image limit သည် 8 MB ဖြစ်သည်။
      if (fileBytes.length > 8 * 1024 * 1024) {
        throw Exception('ပုံအရွယ်အစားသည် 8 MB ထက် မကျော်ရပါ။');
      }

      currentStep = 'Firebase Token ရယူခြင်း';
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        throw Exception('Firebase Authentication Token မရရှိပါ။');
      }

      // Presigned URL မသုံးတော့ပါ။ ပုံကို Render သို့ပို့ပြီး
      // Render Backend က R2 သို့ upload လုပ်ပေးမည်။
      currentStep = 'Render မှတစ်ဆင့် R2 Upload';
      final uri = Uri.parse('$backendBaseUrl/api/storage/upload-product')
          .replace(queryParameters: {
        'contentType': contentType,
      });

      final response = await http
          .put(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': contentType,
              'Accept': 'application/json',
            },
            body: fileBytes,
          )
          .timeout(const Duration(seconds: 120));

      debugPrint('[ShopUpload] Render upload status: ${response.statusCode}');

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception(
          'Render Upload API က ${response.statusCode} ပြန်ပေးသည်။ '
          '${response.body}',
        );
      }

      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw Exception('Backend Response JSON ပုံစံ မမှန်ပါ။');
      }

      final publicUrl = decoded['publicUrl']?.toString();
      if (publicUrl == null || publicUrl.isEmpty) {
        throw Exception('Backend မှ publicUrl မရရှိပါ။');
      }

      debugPrint('[ShopUpload] Product image uploaded successfully.');
      return publicUrl;
    } on http.ClientException catch (e, stackTrace) {
      debugPrint('[ShopUpload] Client error at $currentStep: $e');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$currentStep ချိတ်ဆက်မှု မအောင်မြင်ပါ: $e'),
            duration: const Duration(seconds: 8),
          ),
        );
      }
      return null;
    } catch (e, stackTrace) {
      debugPrint('[ShopUpload] Failed at $currentStep: $e');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$currentStep မအောင်မြင်ပါ: $e'),
            duration: const Duration(seconds: 8),
          ),
        );
      }
      return null;
    }
  }

  // 🟢 Backend ဆီသို့ ပစ္စည်းအချက်အလက် ပို့သိမ်းခြင်း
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

      String imageUrl = '';
      
      // ပုံရွေးထားရင် R2 ကို အရင်တင်မယ်
      if (_pickedImage != null) {
        final uploadedUrl = await _uploadImageToR2(_pickedImage!);
        if (uploadedUrl == null) {
          throw Exception("ပုံတင်ခြင်း မအောင်မြင်လို့ ပစ္စည်းမတင်နိုင်ပါ");
        }
        imageUrl = uploadedUrl;
      }

      final token = await user.getIdToken();
      
      // 🟢 Backend API ဆီသို့ ပစ္စည်းအချက်အလက် ပို့ခြင်း
      final response = await http.post(
        Uri.parse('$backendBaseUrl/api/products'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'name': _nameController.text.trim(),
          'price': double.tryParse(_priceController.text.trim()) ?? 0,
          'description': _descController.text.trim(),
          'category': _selectedCategory,
          'image': imageUrl, 
          'sellerId': user.uid,
          'sellerName': user.displayName ?? user.email ?? 'အမည်မသိ',
        }),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('ပစ္စည်း တင်ခြင်း အောင်မြင်ပါသည်')),
          );
          Navigator.pop(context); // ပင်မစာမျက်နှာကို ပြန်သွားရန်
        }
      } else {
        throw Exception('ပစ္စည်းတင်မရပါ - ${response.body}');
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
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('ပစ္စည်း တင်ရန်')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ပုံရွေးချယ်သည့် နေရာ
          GestureDetector(
            onTap: _pickImage,
            child: Container(
              height: 180,
              width: double.infinity,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
                image: _pickedImage != null
                    ? DecorationImage(image: FileImage(_pickedImage!), fit: BoxFit.cover)
                    : null,
              ),
              child: _pickedImage == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_photo_alternate_outlined, size: 48, color: theme.disabledColor),
                        const SizedBox(height: 8),
                        Text('ပစ္စည်းပုံ ထည့်ရန်', style: TextStyle(color: theme.disabledColor)),
                      ],
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _nameController,
            decoration: const InputDecoration(
              labelText: 'ပစ္စည်းအမည်',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.shopping_bag_outlined),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _priceController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'ဈေးနှုန်း (ကျပ်)',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.attach_money),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _selectedCategory,
            decoration: const InputDecoration(
              labelText: 'အမျိုးအစား',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.category_outlined),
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
            controller: _descController,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'ဖော်ပြချက်',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 24),
          _isLoading
              ? const Center(child: CircularProgressIndicator())
              : ElevatedButton(
                  onPressed: _submitProduct,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('ပစ္စည်းတင်မည်', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
        ],
      ),
    );
  }
}