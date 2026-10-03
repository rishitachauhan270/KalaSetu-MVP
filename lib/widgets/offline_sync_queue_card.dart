import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// One product in the offline queue (demo data only).
class OfflineQueueItem {
  const OfflineQueueItem({required this.name, required this.icon, required this.color});

  final String name;
  final IconData icon;
  final Color color;
}

/// UI PREVIEW of "offline-first + auto-sync" on मेरी कार्यशाला: products
/// saved on the phone, waiting to be published when internet returns.
/// STATIC DEMO DATA — nothing is stored, detected, queued or uploaded, and
/// the tiles do nothing when tapped. Always Hindi.
class OfflineSyncQueueCard extends StatelessWidget {
  const OfflineSyncQueueCard({super.key});

  static const List<OfflineQueueItem> demoItems = [
    OfflineQueueItem(name: 'बाँस की टोकरी', icon: Icons.shopping_basket_outlined, color: AppTheme.mustardGold),
    OfflineQueueItem(name: 'मिट्टी का दीपक', icon: Icons.local_fire_department_outlined, color: AppTheme.terracotta),
    OfflineQueueItem(name: 'हाथ से बुना दुपट्टा', icon: Icons.checkroom_outlined, color: AppTheme.navyIndigo),
    OfflineQueueItem(name: 'लकड़ी की सजावटी वस्तु', icon: Icons.chair_outlined, color: AppTheme.forestGreen),
  ];

  static const String title = 'ऑफलाइन में सहेजे गए उत्पाद';
  static const String savedLocally = 'फ़ोन में सहेजा गया';
  static const String waitingForSync = 'सिंक होने की प्रतीक्षा में';
  static const String autoPublishMessage = 'इंटरनेट आने पर अपने-आप प्रकाशित होंगे';

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('offline-sync-queue'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: AppTheme.goldLight,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.mustardGold.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cloud_off_outlined, size: 20, color: AppTheme.terracotta),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  title,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.terracotta,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${demoItems.length}',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // The queue: a horizontal row of saved products.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < demoItems.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  _itemTile(demoItems[i], i),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Row(
            children: [
              Icon(Icons.cloud_sync_outlined, size: 18, color: AppTheme.forestGreen),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  autoPublishMessage,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.forestGreen),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _itemTile(OfflineQueueItem item, int index) {
    return Container(
      key: Key('offline-queue-item-$index'),
      width: 132,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: item.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(item.icon, size: 20, color: item.color),
              ),
              const Spacer(),
              const Icon(Icons.hourglass_top_rounded, size: 16, color: AppTheme.statusProcessing),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textDark, height: 1.25),
          ),
          const SizedBox(height: 6),
          const Row(
            children: [
              Icon(Icons.phone_android, size: 12, color: AppTheme.textMuted),
              SizedBox(width: 3),
              Expanded(
                child: Text(
                  savedLocally,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          const Row(
            children: [
              Icon(Icons.cloud_upload_outlined, size: 12, color: AppTheme.statusProcessing),
              SizedBox(width: 3),
              Expanded(
                child: Text(
                  waitingForSync,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppTheme.statusProcessing),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
