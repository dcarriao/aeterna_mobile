import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/pessoa.dart';

class GooglePlayProduct {
  const GooglePlayProduct({required this.productId, required this.basePlanId, required this.offerId, required this.offerToken, required this.formattedPrice, required this.billingPeriod, required this.title, required this.description});
  final String productId;
  final String basePlanId;
  final String offerId;
  final String offerToken;
  final String formattedPrice;
  final String billingPeriod;
  final String title;
  final String description;
}

class GooglePurchaseReadiness {
  const GooglePurchaseReadiness({required this.enabled, required this.reason, this.activeProvider});
  final bool enabled;
  final String reason;
  final String? activeProvider;
}

class GooglePlayBillingService {
  GooglePlayBillingService._();
  static final instance = GooglePlayBillingService._();
  static const productIds = <String>['aeterna_200mb', 'aeterna_500mb', 'aeterna_1gb', 'aeterna_2gb', 'aeterna_unlimited'];
  static const _channel = MethodChannel('com.aeterna.app/googleplay');
  final _updates = StreamController<Map<String, dynamic>>.broadcast();
  List<GooglePlayProduct> _products = const [];
  String? _obfuscatedAccountId;
  bool _initialized = false;

  List<GooglePlayProduct> get products => _products;
  bool get available => Platform.isAndroid && _initialized;
  Stream<Map<String, dynamic>> get purchaseUpdates => _updates.stream;

  Future<void> initialize() async {
    if (!Platform.isAndroid || _initialized) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'purchaseUpdate' && call.arguments is Map) {
        final update = Map<String, dynamic>.from(call.arguments as Map);
        _updates.add(update);
        unawaited(processPurchaseUpdate(update));
      }
      return null;
    });
    _obfuscatedAccountId = (await PessoaRepository.supabaseClient.rpc('google_get_obfuscated_account_id')).toString();
    final rows = await _channel.invokeMethod<List<dynamic>>('loadProducts', productIds) ?? const [];
    _products = rows.map((row) {
      final map = Map<String, dynamic>.from(row as Map);
      return GooglePlayProduct(productId: map['productId'] as String, basePlanId: map['basePlanId'] as String? ?? '', offerId: map['offerId'] as String? ?? '', offerToken: map['offerToken'] as String? ?? '', formattedPrice: map['formattedPrice'] as String? ?? '', billingPeriod: map['billingPeriod'] as String? ?? '', title: map['title'] as String? ?? '', description: map['description'] as String? ?? '');
    }).toList();
    _initialized = true;
  }

  Future<GooglePurchaseReadiness> readiness() async {
    final rows = await PessoaRepository.supabaseClient.rpc('google_purchase_readiness') as List;
    if (rows.isEmpty) return const GooglePurchaseReadiness(enabled: false, reason: 'google_processing_disabled');
    final map = Map<String, dynamic>.from(rows.first as Map);
    return GooglePurchaseReadiness(enabled: map['enabled'] == true, reason: map['reason'] as String? ?? 'unknown', activeProvider: map['active_provider'] as String?);
  }

  Future<void> purchase(GooglePlayProduct product) async {
    await initialize();
    if (_obfuscatedAccountId == null) throw StateError('Identificador Google indisponível.');
    await _channel.invokeMethod('purchase', {'productId': product.productId, 'offerToken': product.offerToken, 'obfuscatedAccountId': _obfuscatedAccountId});
  }

  Future<int> restore() async {
    await initialize();
    final rows = await _channel.invokeMethod<List<dynamic>>('queryPurchases') ?? const [];
    var sent = 0;
    for (final raw in rows) {
      final map = Map<String, dynamic>.from(raw as Map);
      if (map['purchaseToken'] is String) {
        await _sendToBackend(map['purchaseToken'] as String, 'restore');
        sent++;
      }
    }
    return sent;
  }

  Future<void> processPurchaseUpdate(Map<String, dynamic> update) async {
    if (update['status'] != 'purchase') return;
    final token = update['purchaseToken'] as String?;
    final state = update['purchaseState'];
    if (token == null || state != 1) return;
    await _sendToBackend(token, 'purchase');
  }

  Future<void> openManageSubscriptions() async => _channel.invokeMethod('manageSubscriptions');

  Future<void> _sendToBackend(String purchaseToken, String operation) async {
    final response = await PessoaRepository.supabaseClient.functions.invoke('google-purchase', body: {'purchase_token': purchaseToken, 'operation': operation});
    if (response.data is Map && response.data['accepted'] != true) throw StateError('Compra Google não aceita pelo backend.');
  }
}
