import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/artisan_narration.dart';
import '../../l10n/artisan_strings.dart';
import '../../models/order_model.dart';
import '../../models/product_model.dart';
import '../../services/api_service.dart';
import '../../services/camera_picker_service.dart';
import '../../theme/app_theme.dart';
import '../../providers/app_state.dart';
import '../../widgets/decorative_background.dart';
import '../../widgets/status_badge.dart';
import '../../widgets/custom_navbar.dart';
import '../../widgets/craft_floating_buttons.dart';
import '../../widgets/narration_highlight.dart';
import '../../widgets/narration_roll_panel.dart';
import '../../widgets/narration_speaker_button.dart';
import '../../widgets/offline_sync_queue_card.dart';
import 'ai_product_upload_screen.dart';
import '../customer/customer_home_screen.dart';

class ArtisanDashboardScreen extends StatefulWidget {
  const ArtisanDashboardScreen({super.key});

  @override
  State<ArtisanDashboardScreen> createState() =>
      _ArtisanDashboardScreenState();
}

class _ArtisanDashboardScreenState extends State<ArtisanDashboardScreen> {
  int _navIndex = 0;
  Map<String, dynamic>? _liveStats;

  @override
  void initState() {
    super.initState();
    _loadLiveStats();
  }

  Future<void> _loadLiveStats() async {
    final stats = await ApiService.fetchArtisanStats();

    if (mounted && stats != null) {
      setState(() {
        _liveStats = stats;
      });
    }
  }

  void _onNavTap(int index) {
    setState(() => _navIndex = index);

    if (index == 2) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => const AiProductUploadScreen(),
        ),
      );
    } else if (index == 4) {
      _showSwitchRoleDialog();
    }
  }

  void _showSwitchRoleDialog() {
    final s = ArtisanStrings.of(context, listen: false);

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(24),
        ),
      ),
      builder: (context) {
        final appState = Provider.of<AppState>(
          context,
          listen: false,
        );

        return Container(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppTheme.forestGreen,
                    child: const Text(
                      'A',
                      style: TextStyle(
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        appState.currentUser?.name ?? s.artisanFallbackName,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        s.profileSubtitle,
                        style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const Divider(height: 32),

              ListTile(
                leading: const Icon(
                  Icons.camera_alt_outlined,
                  color: AppTheme.forestGreen,
                ),
                title: Text(
                  s.updateProfilePicture,
                ),
                subtitle: Text(
                  s.updateProfilePictureSubtitle,
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                ),
                onTap: () async {
                  Navigator.of(context).pop();

                  final result =
                      await CameraPickerService.pickOrCaptureImage(
                    context,
                    title: s.profilePhotoPickerTitle,
                    strings: s,
                  );

                  if (result != null) {
                    final success =
                        await ApiService.updateArtisanAvatar(
                      result.imageUrl,
                    );

                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            success
                                ? s.profilePhotoUpdated
                                : s.profilePhotoUpdateFailed,
                          ),
                          backgroundColor: success
                              ? AppTheme.forestGreen
                              : Colors.red,
                        ),
                      );
                    }
                  }
                },
              ),

              ListTile(
                leading: const Icon(
                  Icons.storefront_outlined,
                  color: AppTheme.terracotta,
                ),
                title: Text(
                  s.openCustomerMarketplace,
                ),
                subtitle: Text(
                  s.openCustomerMarketplaceSubtitle,
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                ),
                onTap: () {
                  Navigator.of(context).pop();

                  /*
                   * IMPORTANT:
                   * We do NOT call appState.setRole() here.
                   *
                   * The authenticated backend role remains authoritative.
                   *
                   * This navigation only opens the marketplace UI.
                   */
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) =>
                          const CustomerHomeScreen(),
                    ),
                  );
                },
              ),

              ListTile(
                leading: const Icon(
                  Icons.language,
                  color: AppTheme.forestGreen,
                ),
                title: Text(
                  s.bhashiniLanguage,
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                ),
                onTap: () {
                  Navigator.of(context).pop();
                },
              ),

              ListTile(
                leading: const Icon(
                  Icons.logout,
                  color: Colors.red,
                ),
                title: Text(
                  s.logout,
                  style: const TextStyle(
                    color: Colors.red,
                  ),
                ),
                onTap: () {
                  Navigator.of(context).pop();

                  final appState = Provider.of<AppState>(
                    context,
                    listen: false,
                  );

                  appState.logout();

                  Navigator.of(context).pushReplacementNamed('/');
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
    final appState = Provider.of<AppState>(context);
    final orders = appState.orders;
    final s = ArtisanStrings.of(context);

    // The three cards' values — the speaker narrates exactly these.
    final productCountText = _liveStats?['total_products']?.toString() ??
        '${appState.allProducts.length}';
    final orderCountText =
        _liveStats?['total_orders']?.toString() ?? '${orders.length}';
    final earningsText = _liveStats != null
        ? (_liveStats!['total_revenue'] as num).toStringAsFixed(0)
        : null;

    return Scaffold(
      body: DecorativeBackground(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 12,
              ),
              child: Row(
                mainAxisAlignment:
                    MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: _showSwitchRoleDialog,
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: const BoxDecoration(
                        color: AppTheme.forestGreen,
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: Text(
                          'A',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ),

                  Text(
                    s.dashboardTitle,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.forestGreenDark,
                    ),
                  ),

                  Row(
                    children: [
                      NarrationHighlightTarget(
                        id: NarrationTargets.speaker,
                        shape: BoxShape.circle,
                        child: NarrationSpeakerButton(
                          segments: () => ArtisanNarration.dashboardSegments(
                            productCount: productCountText,
                            orderCount: orderCountText,
                            earnings: earningsText,
                            orders: orders
                                .map(NarrationOrder.fromOrder)
                                .toList(),
                            offlineQueueCount:
                                OfflineSyncQueueCard.demoItems.length,
                          ),
                          tooltip: s.dashboardOverviewTooltip,
                          size: 38,
                          glowColor: AppTheme.forestGreen,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Stack(
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.notifications_outlined,
                              size: 24,
                            ),
                            color: AppTheme.textDark,
                            onPressed: () {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(
                                SnackBar(
                                  content: Text(
                                    s.dashboardOrdersNotification(orders.length),
                                  ),
                                  duration: const Duration(
                                    milliseconds: 1500,
                                  ),
                                ),
                              );
                            },
                          ),
                          Positioned(
                            right: 12,
                            top: 10,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration:
                                  const BoxDecoration(
                                color: AppTheme.terracotta,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                ),
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    // Offline-first + auto-sync: UI preview, static demo data.
                    // A compact bar; rolls open on tap or while the
                    // narration talks about it.
                    const SizedBox(height: 6),
                    NarrationRollPanel(
                      key: const Key('offline-queue-panel'),
                      narrates: (id) => id == NarrationTargets.offlineQueue,
                      collapsed: (toggle) => RollPanelBar(
                        icon: Icons.cloud_off_rounded,
                        title: OfflineSyncQueueCard.title,
                        color: AppTheme.terracotta,
                        onTap: toggle,
                      ),
                      expanded: (toggle) => GestureDetector(
                        onTap: toggle,
                        child: const NarrationHighlightTarget(
                          id: NarrationTargets.offlineQueue,
                          child: OfflineSyncQueueCard(),
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    NarrationHighlightTarget(
                      id: NarrationTargets.metrics,
                      child: Row(
                      children: [
                        Expanded(
                          child: _buildMetricCard(
                            value: productCountText,
                            label: s.metricTotalProducts,
                            icon: Icons.soup_kitchen_outlined,
                            iconColor:
                                AppTheme.terracotta,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildMetricCard(
                            value: orderCountText,
                            label: s.metricOrders,
                            icon:
                                Icons.inventory_2_outlined,
                            iconColor:
                                AppTheme.forestGreen,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildMetricCard(
                            value: earningsText != null
                                ? '₹$earningsText'
                                : '₹0',
                            label: s.metricEarnings,
                            icon:
                                Icons.currency_rupee,
                            iconColor:
                                AppTheme.mustardGold,
                          ),
                        ),
                      ],
                    ),
                    ),

                    const SizedBox(height: 20),

                    NarrationHighlightTarget(
                      id: NarrationTargets.addProduct,
                      borderRadius: const BorderRadius.all(Radius.circular(25)),
                      child: SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (context) =>
                                  const AiProductUploadScreen(),
                            ),
                          );
                        },
                        style:
                            ElevatedButton.styleFrom(
                          backgroundColor:
                              AppTheme.forestGreen,
                          foregroundColor:
                              Colors.white,
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(25),
                          ),
                          elevation: 1,
                        ),
                        icon: const Icon(
                          Icons.add_circle_outline,
                          size: 20,
                        ),
                        label: Text(
                          s.addNewProduct,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight:
                                FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    ),

                    const SizedBox(height: 26),

                    // Recent orders: a compact bar; rolls open on tap or
                    // while the narration talks about the orders.
                    NarrationRollPanel(
                      key: const Key('recent-orders-panel'),
                      narrates: (id) =>
                          id == NarrationTargets.recentOrders ||
                          id == NarrationTargets.viewAll ||
                          NarrationTargets.isOrder(id),
                      collapsed: (toggle) => RollPanelBar(
                        icon: Icons.inventory_2_outlined,
                        title: s.recentOrders,
                        onTap: toggle,
                      ),
                      expanded: (toggle) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    Row(
                      mainAxisAlignment:
                          MainAxisAlignment.spaceBetween,
                      children: [
                        InkWell(
                          key: const Key('recent-orders-collapse'),
                          onTap: toggle,
                          borderRadius: BorderRadius.circular(8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                        NarrationHighlightTarget(
                          id: NarrationTargets.recentOrders,
                          borderRadius: const BorderRadius.all(Radius.circular(8)),
                          child: Text(
                            s.recentOrders,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight:
                                  FontWeight.w700,
                              color: AppTheme.textDark,
                            ),
                          ),
                        ),
                              const Icon(
                                Icons.expand_less_rounded,
                                color: AppTheme.forestGreen,
                                size: 28,
                              ),
                            ],
                          ),
                        ),
                        NarrationHighlightTarget(
                          id: NarrationTargets.viewAll,
                          borderRadius: const BorderRadius.all(Radius.circular(20)),
                          child: TextButton(
                          onPressed: () {
                            ScaffoldMessenger.of(context)
                                .showSnackBar(
                              SnackBar(
                                content: Text(
                                  s.showingOrders(orders.length),
                                ),
                                duration:
                                    const Duration(
                                  milliseconds: 1200,
                                ),
                              ),
                            );
                          },
                          child: Text(
                            s.viewAll,
                            style: const TextStyle(
                              color:
                                  AppTheme.terracotta,
                              fontSize: 13,
                              fontWeight:
                                  FontWeight.w600,
                            ),
                          ),
                        ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 6),

                    if (orders.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 32,
                        ),
                        child: Center(
                          child: Text(
                            s.noOrdersFound,
                            style: const TextStyle(
                              color:
                                  AppTheme.textMuted,
                            ),
                          ),
                        ),
                      )
                    else
                      ListView.separated(
                        shrinkWrap: true,
                        physics:
                            const NeverScrollableScrollPhysics(),
                        itemCount: orders.length,
                        separatorBuilder:
                            (context, index) =>
                                const SizedBox(height: 10),
                        itemBuilder:
                            (context, index) {
                          final order = orders[index];

                          return NarrationHighlightTarget(
                            id: NarrationTargets.order(index),
                            child: Container(
                            padding:
                                const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            decoration:
                                BoxDecoration(
                              color: Colors.white,
                              borderRadius:
                                  BorderRadius.circular(
                                16,
                              ),
                              border: Border.all(
                                color:
                                    AppTheme.borderLight,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black
                                      .withOpacity(0.02),
                                  blurRadius: 8,
                                  offset:
                                      const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                _buildOrderThumbnail(
                                  _productFor(
                                    appState.allProducts,
                                    order.productId,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment
                                            .start,
                                    children: [
                                      Text(
                                        order.productName,
                                        maxLines: 1,
                                        overflow:
                                            TextOverflow
                                                .ellipsis,
                                        style:
                                            const TextStyle(
                                          fontSize: 14,
                                          fontWeight:
                                              FontWeight
                                                  .w600,
                                          color:
                                              AppTheme
                                                  .textDark,
                                        ),
                                      ),
                                      const SizedBox(
                                        height: 4,
                                      ),
                                      Text(
                                        _orderBuyerLine(
                                          s,
                                          order,
                                        ),
                                        maxLines: 1,
                                        overflow:
                                            TextOverflow
                                                .ellipsis,
                                        style:
                                            const TextStyle(
                                          fontSize: 12,
                                          color:
                                              AppTheme
                                                  .textDark,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment
                                          .end,
                                  children: [
                                    Text(
                                      s.orderStatusLabel,
                                      style:
                                          const TextStyle(
                                        fontSize: 10,
                                        color:
                                            AppTheme
                                                .textMuted,
                                      ),
                                    ),
                                    const SizedBox(
                                      height: 4,
                                    ),
                                    StatusBadge(
                                      status: order.status,
                                      strings: s,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          );
                        },
                      ),
                    ],
                      ),
                    ),

                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),

            CraftFloatingButtons(
              strings: s,
              highlightId: NarrationTargets.kalaSathi,
            ),
          ],
        ),
      ),
      bottomNavigationBar:
          CustomBottomNavBar(
        currentIndex: _navIndex,
        onTap: _onNavTap,
        isArtisan: true,
        strings: s,
      ),
    );
  }

  /// The ordered product in the catalogue, for its photo; null if absent.
  ProductModel? _productFor(List<ProductModel> products, int productId) {
    for (final product in products) {
      if (product.id == productId) return product;
    }
    return null;
  }

  /// The buyer (when known) and the quantity, e.g. "ग्राहक: … • मात्रा: 1".
  String _orderBuyerLine(ArtisanStrings s, OrderModel order) {
    final customer = order.customerName;
    return [
      if (customer != null && customer.isNotEmpty) s.orderCustomer(customer),
      s.orderQuantity(order.quantity),
    ].join(' • ');
  }

  /// The product's own photo; a neutral icon when it has none / fails.
  Widget _buildOrderThumbnail(ProductModel? product) {
    final placeholder = Container(
      width: 48,
      height: 48,
      color: AppTheme.surfaceWarm,
      child: const Icon(
        Icons.inventory_2_outlined,
        size: 22,
        color: AppTheme.textMuted,
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: product == null || product.imageUrl.isEmpty
          ? placeholder
          : Image.network(
              product.imageUrl,
              key: ValueKey('order-thumb-${product.id}'),
              width: 48,
              height: 48,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => placeholder,
            ),
    );
  }

  Widget _buildMetricCard({
    required String value,
    required String label,
    required IconData icon,
    required Color iconColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(
        vertical: 16,
        horizontal: 10,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppTheme.borderLight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Icon(
            icon,
            color: iconColor,
            size: 24,
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppTheme.textDark,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              color: AppTheme.textMuted,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
