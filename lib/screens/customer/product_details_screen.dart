import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../theme/app_theme.dart';
import '../../models/product_model.dart';
import '../../providers/app_state.dart';
import '../../services/api_service.dart';
import '../../widgets/decorative_background.dart';
import '../../widgets/craft_floating_buttons.dart';
import '../../widgets/accessible_speaker_button.dart';
import '../../widgets/product_b2b_section.dart';
import 'cart_checkout_screen.dart';

class ProductDetailsScreen extends StatefulWidget {
  final ProductModel product;

  const ProductDetailsScreen({super.key, required this.product});

  @override
  State<ProductDetailsScreen> createState() => _ProductDetailsScreenState();
}

class _ProductDetailsScreenState extends State<ProductDetailsScreen> {
  int _quantity = 1;

  void _incrementQty() => setState(() => _quantity++);
  void _decrementQty() {
    if (_quantity > 1) {
      setState(() => _quantity--);
    }
  }

  void _handleAddToCart() {
    final appState = Provider.of<AppState>(context, listen: false);
    appState.addToCart(widget.product, quantity: _quantity);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Added $_quantity × ${widget.product.name} to cart!'),
        backgroundColor: AppTheme.navyIndigo,
        action: SnackBarAction(
          label: 'VIEW CART',
          textColor: AppTheme.mustardGold,
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => const CartCheckoutScreen(),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final totalPrice = product.price * _quantity;

    return Scaffold(
      body: DecorativeBackground(
        child: Column(
          children: [
            // Top App Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const Text(
                    'Product Details',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textDark,
                    ),
                  ),
                  Row(
                    children: [
                      AccessibleSpeakerButton(
                        textToRead:
                            '${product.name}. ${product.description}. Price: ₹${product.price.toStringAsFixed(0)}. Made in ${product.madeIn} by ${product.sellerName}.',
                        tooltip: 'Listen to product story via Bhashini TTS',
                        size: 38,
                        glowColor: AppTheme.terracotta,
                      ),
                      const SizedBox(width: 4),
                      Consumer<AppState>(
                        builder: (context, appState, child) {
                          final isLiked = appState.isLiked(product.id);
                          return IconButton(
                            icon: Icon(
                              isLiked ? Icons.favorite : Icons.favorite_border,
                              color: isLiked ? Colors.red : AppTheme.textDark,
                              size: 22,
                            ),
                            onPressed: () => appState.toggleLike(product.id),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Scrollable Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Hero Product Image
                    ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        height: 260,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceWarm,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Image.network(
                          ApiService.resolveImageUrl(product.imageUrl),
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          errorBuilder: (context, error, stackTrace) =>
                              const Center(
                                child: Icon(
                                  Icons.broken_image,
                                  size: 48,
                                  color: AppTheme.textMuted,
                                ),
                              ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Title and Price Row
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            product.name,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                              letterSpacing: 0.1,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          '₹${product.price.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 6),

                    // Artisan Attribution
                    GestureDetector(
                      onTap: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Crafted with authentic tradition by ${product.sellerName} (${product.sellerLocation})',
                            ),
                          ),
                        );
                      },
                      child: Text(
                        'By ${product.sellerName} • ${product.sellerTitle}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.terracotta,
                        ),
                      ),
                    ),

                    // Geotag UI demo: only when the artisan added the demo
                    // location to THIS product on Create with AI (in memory).
                    if (context.select<AppState, String?>(
                          (s) => s.demoCraftedIn(product.id),
                        ) ==
                        AppState.demoArtisanLocation) ...[
                      const SizedBox(height: 4),
                      const Text(
                        '📍 Crafted in ${AppState.demoArtisanLocation}',
                        key: Key('crafted-in-location'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),

                    // Product Story & Description
                    Text(
                      product.description,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: Color(0xFF4A4540),
                        fontWeight: FontWeight.w400,
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Specification Badges (MATERIAL & MADE IN). MATERIAL
                    // only when the product has a real stored material —
                    // never a guessed one.
                    Row(
                      children: [
                        if (product.material != null) ...[
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppTheme.borderLight),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'MATERIAL',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textMuted,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  product.material!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppTheme.borderLight),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'MADE IN',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textMuted,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  product.madeIn,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // Read-only B2B / bulk info — only for products with an
                    // active B2B listing. Retail price, quantity and cart
                    // below are unchanged.
                    if (product.b2b != null) ...[
                      ProductB2BSection(info: product.b2b!),
                      const SizedBox(height: 18),
                    ],

                    // Ask the Artisan (WhatsApp) — UI only for now: no number
                    // is shown and nothing is opened yet.
                    Container(
                      key: const Key('ask-artisan-whatsapp'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppTheme.borderLight),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.chat_bubble_outline,
                                size: 18,
                                color: AppTheme.terracotta,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Ask the Artisan',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textDark,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Have questions about this product?',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppTheme.textMuted,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Container(
                            height: 46,
                            width: double.infinity,
                            decoration: BoxDecoration(
                              color: _whatsAppGreen,
                              borderRadius: BorderRadius.circular(23),
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _WhatsAppLogo(size: 24, color: Colors.white),
                                SizedBox(width: 10),
                                Text(
                                  'Chat on WhatsApp',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Quantity Stepper Row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Quantity',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textDark,
                          ),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppTheme.borderLight),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.remove, size: 16),
                                color: AppTheme.textDark,
                                onPressed: _decrementQty,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                padding: EdgeInsets.zero,
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Text(
                                  '$_quantity',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.add, size: 16),
                                color: AppTheme.textDark,
                                onPressed: _incrementQty,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                padding: EdgeInsets.zero,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 18),

                    // Primary Add to Cart Button (Deep Indigo Navy)
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: _handleAddToCart,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.navyIndigo,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(26),
                          ),
                          elevation: 1,
                        ),
                        icon: const Icon(Icons.shopping_bag_outlined, size: 20),
                        label: Text(
                          'Add to cart • ₹${totalPrice.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),

            // Craft & AI Floating Buttons
            const CraftFloatingButtons(),
          ],
        ),
      ),
    );
  }
}

/// WhatsApp's brand green.
const Color _whatsAppGreen = Color(0xFF25D366);

/// The WhatsApp logo without an extra package (Material Icons has none): a
/// round speech-bubble outline with its tail at the bottom left, and a phone
/// handset inside.
class _WhatsAppLogo extends StatelessWidget {
  const _WhatsAppLogo({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _WhatsAppBubblePainter(color),
        child: Center(
          child: Icon(Icons.call, size: size * 0.48, color: color),
        ),
      ),
    );
  }
}

class _WhatsAppBubblePainter extends CustomPainter {
  _WhatsAppBubblePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * 0.42;
    Offset onCircle(double degrees) {
      final radians = degrees * math.pi / 180;
      return center + Offset(math.cos(radians), math.sin(radians)) * radius;
    }

    // Circle from the tail's upper edge all the way round to its lower edge,
    // then out to the tail tip (bottom left) and back.
    const tailStart = 128.0;
    const tailEnd = 98.0;
    final path = Path()
      ..addArc(
        Rect.fromCircle(center: center, radius: radius),
        tailStart * math.pi / 180,
        (360 - (tailStart - tailEnd)) * math.pi / 180,
      )
      ..lineTo(center.dx - radius * 1.08, center.dy + radius * 1.08)
      ..lineTo(onCircle(tailStart).dx, onCircle(tailStart).dy);

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.shortestSide * 0.085
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_WhatsAppBubblePainter oldDelegate) => oldDelegate.color != color;
}
