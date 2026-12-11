import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/pessoa.dart';

class AppleStoreKitProduct {
  const AppleStoreKitProduct({required this.id, required this.displayPrice, required this.displayName, required this.description, this.periodValue, this.periodUnit});
  final String id;
  final String displayPrice;
  final String displayName;
  final String description;
  final int? periodValue;
  final String? periodUnit;

  String get periodLabel => switch (periodUnit) {
        'month' => periodValue == 1 ? 'mês' : '$periodValue meses',
        'year' => periodValue == 1 ? 'ano' : '$periodValue anos',
        'week' => periodValue == 1 ? 'semana' : '$periodValue semanas',
        'day' => periodValue == 1 ? 'dia' : '$periodValue dias',
        _ => 'período',
      };
}

class ApplePurchaseReadiness {
  const ApplePurchaseReadiness({required this.enabled, required this.reason, this.activeProvider});
  final bool enabled;
  final String reason;
  final String? activeProvider;
}

class AppleStoreKitService {
  AppleStoreKitService._();
  static final instance = AppleStoreKitService._();

  static const productIds = <String>[
    'aeterna_200mb_monthly',
    'aeterna_200mb_yearly',
    'aeterna_500mb_monthly',
    'aeterna_500mb_yearly',
    'aeterna_1gb_monthly',
    'aeterna_1gb_yearly',
    'aeterna_2gb_monthly',
    'aeterna_2gb_yearly',
    'aeterna_unlimited_monthly',
    'aeterna_unlimited_yearly',
  ];

  static const _channel = MethodChannel('com.aeterna.app/storekit2');
  final _updates = StreamController<Map<String, dynamic>>.broadcast();
  List<AppleStoreKitProduct> _products = const [];
  String? _appAccountToken;
  bool _initialized = false;

  List<AppleStoreKitProduct> get products => _products;
  bool get available => Platform.isIOS && _initialized;
  Stream<Map<String, dynamic>> get transactionUpdates => _updates.stream;

  Future<void> initialize() async {
    if (!Platform.isIOS || _initialized) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'transactionUpdate' && call.arguments is Map) {
        _updates.add(Map<String, dynamic>.from(call.arguments as Map));
      }
      return null;
    });
    final token = await PessoaRepository.supabaseClient.rpc('apple_get_app_account_token');
    _appAccountToken = token.toString();
    final rows = await _channel.invokeMethod<List<dynamic>>('loadProducts', productIds) ?? const [];
    _products = rows.map((row) {
      final map = Map<String, dynamic>.from(row as Map);
      return AppleStoreKitProduct(
        id: map['id'] as String,
        displayPrice: map['displayPrice'] as String? ?? '',
        displayName: map['displayName'] as String? ?? '',
        description: map['description'] as String? ?? '',
        periodValue: map['periodValue'] as int?,
        periodUnit: map['periodUnit'] as String?,
      );
    }).toList();
    _initialized = true;
  }

  Future<ApplePurchaseReadiness> readiness() async {
    final rows = await PessoaRepository.supabaseClient.rpc('apple_purchase_readiness') as List;
    if (rows.isEmpty) return const ApplePurchaseReadiness(enabled: false, reason: 'apple_processing_disabled');
    final map = Map<String, dynamic>.from(rows.first as Map);
    return ApplePurchaseReadiness(enabled: map['enabled'] == true, reason: map['reason'] as String? ?? 'unknown', activeProvider: map['active_provider'] as String?);
  }

  Future<String> purchase(String productId) async {
    await initialize();
    final token = _appAccountToken;
    if (token == null) throw StateError('Apple account token indisponível.');
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('purchase', {'productId': productId, 'appAccountToken': token});
    final map = Map<String, dynamic>.from(result ?? const {});
    if (map['status'] == 'pending') return 'pending';
    if (map['status'] == 'cancelled') return 'cancelled';
    final signed = map['signedTransaction'] as String?;
    final transactionId = map['transactionId'] as String?;
    if (signed == null || transactionId == null) throw StateError('A Apple não retornou uma transação verificável.');
    await _sendToBackend(signed, 'purchase');
    await _channel.invokeMethod('finishTransaction', transactionId);
    return 'processed';
  }

  Future<int> restore() async {
    await initialize();
    final restored = await _channel.invokeMethod<List<dynamic>>('restore') ?? const [];
    var count = 0;
    for (final raw in restored) {
      final map = Map<String, dynamic>.from(raw as Map);
      final signed = map['signedTransaction'] as String?;
      final transactionId = map['transactionId'] as String?;
      if (signed == null || transactionId == null) continue;
      await _sendToBackend(signed, 'restore');
      await _channel.invokeMethod('finishTransaction', transactionId);
      count++;
    }
    return count;
  }

  Future<void> openManageSubscriptions() async {
    await _channel.invokeMethod('manageSubscriptions');
  }

  Future<void> _sendToBackend(String signedTransaction, String operation) async {
    final response = await PessoaRepository.supabaseClient.functions.invoke('apple-transaction', body: {'signed_transaction': signedTransaction, 'operation': operation});
    if (response.data is Map && response.data['accepted'] != true) throw StateError('A transação Apple não foi aceita pelo backend.');
  }
}
