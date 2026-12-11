import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/billing_mobile_models.dart';
import '../models/pessoa.dart';
import '../services/billing_mobile_service.dart';
import '../services/apple_storekit_service.dart';
import '../services/google_play_billing_service.dart';
import '../theme/app_theme.dart';
import 'preserved_memories_screen.dart';
import 'etr_export_screen.dart';
import 'etr_import_screen.dart';

class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  final _service = BillingMobileService.instance;
  final _currency = NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$');
  BillingMobileSnapshot? _snapshot;
  List<BillingPlanOption> _plans = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String _interval = 'month';
  final _apple = AppleStoreKitService.instance;
  ApplePurchaseReadiness? _appleReadiness;
  bool _appleLoading = false;
  final _google = GooglePlayBillingService.instance;
  GooglePurchaseReadiness? _googleReadiness;
  bool _googleLoading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await Future.wait([
        _service.carregarCatalogo(),
        _service.carregarSnapshot(),
      ]);
      if (!mounted) return;
      setState(() {
        _plans = result[0] as List<BillingPlanOption>;
        _snapshot = result[1] as BillingMobileSnapshot;
        _loading = false;
      });
      await _loadApple();
      await _loadGoogle();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _friendlyError(e);
      });
    }
  }

  Future<void> _loadGoogle() async {
    if (!Platform.isAndroid) return;
    setState(() => _googleLoading = true);
    try {
      await _google.initialize();
      final readiness = await _google.readiness();
      if (mounted) setState(() => _googleReadiness = readiness);
    } catch (_) {
      if (mounted) setState(() => _googleReadiness = const GooglePurchaseReadiness(enabled: false, reason: 'google_play_unavailable'));
    } finally {
      if (mounted) setState(() => _googleLoading = false);
    }
  }

  Future<void> _buyGoogle(GooglePlayProduct product) async {
    setState(() => _busy = true);
    try {
      await _google.purchase(product);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Compra enviada para validação do Google Play.')));
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendlyError(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreGoogle() async {
    setState(() => _busy = true);
    try {
      final count = await _google.restore();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$count assinatura(s) enviada(s) para restauração.')));
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendlyError(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadApple() async {
    if (!Platform.isIOS) return;
    setState(() => _appleLoading = true);
    try {
      await _apple.initialize();
      final readiness = await _apple.readiness();
      if (mounted) setState(() => _appleReadiness = readiness);
    } catch (_) {
      if (mounted) setState(() => _appleReadiness = const ApplePurchaseReadiness(enabled: false, reason: 'apple_store_unavailable'));
    } finally {
      if (mounted) setState(() => _appleLoading = false);
    }
  }

  Future<void> _buyApple(String productId) async {
    setState(() => _busy = true);
    try {
      final status = await _apple.purchase(productId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(status == 'pending' ? 'A compra está pendente de confirmação da Apple.' : 'Compra recebida e enviada para validação.')));
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendlyError(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreApple() async {
    setState(() => _busy = true);
    try {
      final count = await _apple.restore();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$count assinatura(s) enviada(s) para restauração.')));
      await _load();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendlyError(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('storage_capacity_exceeded')) {
      return 'Não há capacidade disponível para concluir esta mudança.';
    }
    if (text.contains('space_member_limit_reached')) {
      return 'Este espaço já atingiu o limite de participantes.';
    }
    if (text.contains('free_plan_cannot_be_shared')) {
      return 'O plano gratuito não pode ser compartilhado.';
    }
    if (text.contains('space_invitation_inactive')) {
      return 'Este convite não está mais disponível.';
    }
    return 'Não foi possível atualizar os dados comerciais. Tente novamente.';
  }

  Future<void> _runAction(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendInvitation() async {
    final controller = TextEditingController();
    final email = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Convidar participante'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'E-mail'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: const Text('Enviar')),
        ],
      ),
    );
    controller.dispose();
    if (email == null) return;
    await _runAction(
      () => _service.enviarConvite(email: email),
      'Convite enviado.',
    );
  }

  void _openPreservedMemories() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PreservedMemoriesScreen()));
  }

  Future<void> _confirmAction({required String title, required String message, required Future<void> Function() action, required String success}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirmar')),
        ],
      ),
    );
    if (confirmed == true) await _runAction(action, success);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Plano e espaço'),
          bottom: const TabBar(
            tabs: [Tab(text: 'Meu plano'), Tab(text: 'Espaço'), Tab(text: 'Planos')],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? _ErrorState(message: _error!, onRetry: _load)
                : TabBarView(
                    children: [
                      _buildPlanTab(),
                      _buildSpaceTab(),
                      _buildCatalogTab(),
                    ],
                  ),
      ),
    );
  }

  Widget _buildPlanTab() {
    final space = _snapshot?.space;
    if (space == null) return const _EmptyState(message: 'Não foi possível encontrar seu espaço de armazenamento.');
    final ratio = space.capacityBytes == null
        ? null
        : (space.consumptionBytes / space.capacityBytes!).clamp(0.0, 1.0);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.workspace_premium_outlined, color: AppColors.dourado),
                  const SizedBox(width: 10),
                  Expanded(child: Text(space.planName, style: const TextStyle(color: AppColors.roxo, fontSize: 22, fontWeight: FontWeight.w800))),
                  if (space.isOwner) const _Badge(label: 'Titular'),
                ]),
                const SizedBox(height: 8),
                Text(space.unlimited ? 'Capacidade ilimitada' : 'Capacidade total: ${_formatBytes(space.capacityBytes!)}', style: const TextStyle(color: AppColors.textoSuave)),
                const SizedBox(height: 20),
                if (space.unlimited)
                  const _UnlimitedBanner()
                else ...[
                  LinearProgressIndicator(value: ratio, minHeight: 10, borderRadius: BorderRadius.circular(8), backgroundColor: AppColors.borda, color: space.overCapacity ? Colors.red : AppColors.dourado),
                  const SizedBox(height: 8),
                  Text('${_formatBytes(space.consumptionBytes)} confirmados de ${_formatBytes(space.capacityBytes!)}', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.roxo)),
                ],
                if (space.overCapacity) ...[
                  const SizedBox(height: 12),
                  const _WarningBanner(text: 'Seu consumo está acima da capacidade atual. Novos uploads ficam bloqueados até haver capacidade disponível.'),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Importar minhas histórias',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.file_upload_outlined, color: AppColors.dourado),
              title: const Text('Restaurar arquivo portátil .etr', style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)),
              subtitle: const Text('Validação, capacidade e seleção antes da gravação'),
              trailing: const Icon(Icons.chevron_right, color: AppColors.textoSuave),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EtrImportScreen())),
            ),
          ),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Exportar minhas histórias',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.file_download_outlined, color: AppColors.dourado),
              title: const Text('Criar arquivo portátil .etr', style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)),
              subtitle: const Text('Disponível para todos os planos'),
              trailing: const Icon(Icons.chevron_right, color: AppColors.textoSuave),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EtrExportScreen())),
            ),
          ),
          if (_snapshot?.preservation != null) ...[
            const SizedBox(height: 16),
            BillingPreservationBanner(notice: _snapshot!.preservation!, onOpen: _openPreservedMemories),
          ],
          const SizedBox(height: 16),
          _SectionCard(child: Column(children: [
            _MetricRow(label: 'Consumo confirmado', value: _formatBytes(space.consumptionBytes)),
            _MetricRow(label: 'Reservas em andamento', value: _formatBytes(space.reservedBytes)),
            _MetricRow(label: 'Saldo disponível', value: space.unlimited ? 'Ilimitado' : _formatBytes(space.availableBytes ?? 0)),
            _MetricRow(label: 'Participantes', value: '${space.memberCount} de ${space.memberLimit}'),
          ])),
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Consumo por participante',
            child: Column(
              children: (_snapshot?.members ?? const <BillingSpaceMember>[]).map((member) => _MemberUsageRow(member: member)).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpaceTab() {
    final snapshot = _snapshot;
    final space = snapshot?.space;
    if (space == null) return const _EmptyState(message: 'Nenhum espaço comercial ativo.');
    final received = (snapshot?.invitations ?? const <BillingSpaceInvitation>[]).where((i) => i.createdByPessoaId != PessoaRepository.usuarioId).toList();
    final sent = (snapshot?.invitations ?? const <BillingSpaceInvitation>[]).where((i) => i.createdByPessoaId == PessoaRepository.usuarioId).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _SectionCard(
            title: 'Participantes',
            trailing: space.isOwner && space.memberCount < space.memberLimit ? IconButton(onPressed: _busy ? null : _sendInvitation, icon: const Icon(Icons.person_add_alt_1_outlined, color: AppColors.roxo), tooltip: 'Convidar') : null,
            child: Column(children: [
              Text('${space.memberCount} de ${space.memberLimit} participantes', style: const TextStyle(color: AppColors.textoSuave)),
              const SizedBox(height: 10),
              ...snapshot!.members.map((member) => _ParticipantTile(
                    member: member,
                    canRemove: space.isOwner && !member.isOwner,
                    onRemove: () => _confirmAction(
                      title: 'Remover participante?',
                      message: 'O consumo e as reservas dessa pessoa voltarão ao espaço gratuito dela. Nenhum conteúdo será apagado.',
                      action: () => _service.removerParticipante(member.pessoaId),
                      success: 'Participante removido.',
                    ),
                  )),
            ]),
          ),
          const SizedBox(height: 16),
          if (received.isNotEmpty) _SectionCard(title: 'Convites recebidos', child: Column(children: received.map((invitation) => _InvitationTile(invitation: invitation, received: true, busy: _busy, onAccept: () => _confirmAction(title: 'Aceitar convite?', message: 'Seu consumo e suas reservas serão transferidos para o espaço comercial. Seus conteúdos continuarão sendo seus.', action: () => _service.aceitarConvite(invitation), success: 'Convite aceito.'), onDecline: () => _runAction(() => _service.recusarConvite(invitation), 'Convite recusado.'))).toList())),
          if (sent.isNotEmpty) _SectionCard(title: 'Convites enviados', child: Column(children: sent.map((invitation) => _InvitationTile(invitation: invitation, received: false, busy: _busy, onCancel: () => _confirmAction(title: 'Cancelar convite?', message: 'A pessoa não poderá mais aceitar este convite.', action: () => _service.cancelarConvite(invitation), success: 'Convite cancelado.'))).toList())),
          if (!space.isOwner) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _busy ? null : () => _confirmAction(title: 'Sair do espaço?', message: 'Seu consumo e suas reservas voltarão ao espaço gratuito. Nenhum conteúdo será apagado.', action: _service.sairDoEspaco, success: 'Você saiu do espaço.'), icon: const Icon(Icons.logout_outlined), label: const Text('Sair do espaço')),
          ],
        ],
      ),
    );
  }

  Widget _buildCatalogTab() {
    return Column(children: [
      const Padding(padding: EdgeInsets.fromLTRB(20, 18, 20, 8), child: _WarningBanner(text: 'A contratação ainda não está disponível no aplicativo. Todos os planos mantêm as mesmas funcionalidades.')),
      if (Platform.isIOS) _buildAppleStoreSection(),
      if (Platform.isAndroid) _buildGooglePlaySection(),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8), child: SegmentedButton<String>(segments: const [ButtonSegment(value: 'month', label: Text('Mensal')), ButtonSegment(value: 'year', label: Text('Anual'))], selected: {_interval}, onSelectionChanged: (value) => setState(() => _interval = value.first))),
      Expanded(child: _plans.isEmpty ? const _EmptyState(message: 'Catálogo indisponível.') : ListView.builder(padding: const EdgeInsets.all(20), itemCount: _plans.length, itemBuilder: (_, index) => _PlanCard(plan: _plans[index], interval: _interval, currency: _currency))),
    ]);
  }

  Widget _buildAppleStoreSection() {
    final readiness = _appleReadiness;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: _SectionCard(
        title: 'Assinatura no iPhone',
        trailing: TextButton(onPressed: _appleLoading || _busy ? null : _restoreApple, child: const Text('Restaurar')),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(readiness?.enabled == true ? 'Preços localizados pela Apple.' : 'A contratação Apple permanece desabilitada até a configuração externa e ativação server-side.', style: const TextStyle(color: AppColors.textoSuave, fontSize: 12)),
          const SizedBox(height: 8),
          if (_apple.products.isEmpty) const Text('Produtos Apple ainda não disponíveis neste ambiente.', style: TextStyle(color: AppColors.textoSuave)),
          ..._apple.products.map((product) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(product.displayName.isEmpty ? product.id : product.displayName, style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)),
                subtitle: Text('${product.displayPrice} / ${product.periodLabel}'),
                trailing: FilledButton(onPressed: readiness?.enabled == true && !_busy ? () => _buyApple(product.id) : null, child: const Text('Assinar')),
              )),
          TextButton.icon(onPressed: _busy ? null : _apple.openManageSubscriptions, icon: const Icon(Icons.open_in_new), label: const Text('Gerenciar assinatura na Apple')),
        ]),
      ),
    );
  }

  Widget _buildGooglePlaySection() {
    final readiness = _googleReadiness;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: _SectionCard(
        title: 'Assinatura no Android',
        trailing: TextButton(onPressed: _googleLoading || _busy ? null : _restoreGoogle, child: const Text('Restaurar')),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(readiness?.enabled == true ? 'Preços localizados pelo Google Play.' : 'A contratação Google permanece desabilitada até a configuração externa e ativação server-side.', style: const TextStyle(color: AppColors.textoSuave, fontSize: 12)),
          const SizedBox(height: 8),
          if (_google.products.isEmpty) const Text('Produtos Google Play ainda não disponíveis neste ambiente.', style: TextStyle(color: AppColors.textoSuave)),
          ..._google.products.map((product) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(product.title.isEmpty ? product.productId : product.title, style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)),
                subtitle: Text('${product.formattedPrice} / ${product.billingPeriod}'),
                trailing: FilledButton(onPressed: readiness?.enabled == true && !_busy && product.offerToken.isNotEmpty ? () => _buyGoogle(product) : null, child: const Text('Assinar')),
              )),
          TextButton.icon(onPressed: _busy ? null : _google.openManageSubscriptions, icon: const Icon(Icons.open_in_new), label: const Text('Gerenciar assinatura no Google Play')),
        ]),
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1000000) return '$bytes bytes';
    final mb = bytes / 1000000;
    if (mb < 1000) return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} MB';
    return '${(mb / 1000).toStringAsFixed(1)} GB';
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({this.title, this.trailing, required this.child});
  final String? title;
  final Widget? trailing;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final heading = title;
    final action = trailing;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borda),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (heading case final value?)
            Row(children: [
              Expanded(child: Text(value, style: const TextStyle(color: AppColors.roxo, fontSize: 16, fontWeight: FontWeight.w800))),
              if (action case final widget?) widget,
            ]),
          if (heading != null) const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(label, style: const TextStyle(color: AppColors.textoSuave)), Text(value, style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700))]));
}

class _MemberUsageRow extends StatelessWidget {
  const _MemberUsageRow({required this.member});
  final BillingSpaceMember member;
  @override
  Widget build(BuildContext context) => ListTile(contentPadding: EdgeInsets.zero, leading: CircleAvatar(backgroundColor: AppColors.fundo, child: Icon(member.isOwner ? Icons.workspace_premium_outlined : Icons.person_outline, color: AppColors.roxo)), title: Text(member.name, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.roxo)), subtitle: Text(member.isOwner ? 'Titular · ${member.email}' : member.email), trailing: Text(_bytes(member.individualBytes), style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.roxo)));
  static String _bytes(int bytes) => bytes < 1000000 ? '$bytes B' : '${(bytes / 1000000).toStringAsFixed(1)} MB';
}

class _ParticipantTile extends StatelessWidget {
  const _ParticipantTile({required this.member, required this.canRemove, required this.onRemove});
  final BillingSpaceMember member;
  final bool canRemove;
  final VoidCallback onRemove;
  @override
  Widget build(BuildContext context) => ListTile(contentPadding: EdgeInsets.zero, leading: Icon(member.isOwner ? Icons.workspace_premium_outlined : Icons.person_outline, color: AppColors.dourado), title: Text(member.name, style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)), subtitle: Text('${member.isOwner ? 'Titular' : 'Participante'} · ${_MemberUsageRow._bytes(member.individualBytes)}'), trailing: canRemove ? IconButton(onPressed: onRemove, icon: const Icon(Icons.person_remove_outlined, color: Colors.red), tooltip: 'Remover') : null);
}

class _InvitationTile extends StatelessWidget {
  const _InvitationTile({required this.invitation, required this.received, required this.busy, this.onAccept, this.onDecline, this.onCancel});
  final BillingSpaceInvitation invitation;
  final bool received;
  final bool busy;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;
  final VoidCallback? onCancel;
  @override
  Widget build(BuildContext context) => ListTile(contentPadding: EdgeInsets.zero, leading: Icon(received ? Icons.mail_outline : Icons.send_outlined, color: AppColors.dourado), title: Text(received ? 'Convite para participar' : invitation.invitedEmail ?? 'Convite enviado', style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w700)), subtitle: Text(invitation.pending ? 'Pendente' : invitation.status), trailing: Wrap(spacing: 4, children: [if (onAccept != null) IconButton(onPressed: busy ? null : onAccept, icon: const Icon(Icons.check, color: AppColors.verdeApoio)), if (onDecline != null) IconButton(onPressed: busy ? null : onDecline, icon: const Icon(Icons.close, color: Colors.red)), if (onCancel != null) IconButton(onPressed: busy ? null : onCancel, icon: const Icon(Icons.cancel_outlined, color: Colors.red))]));
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.interval, required this.currency});
  final BillingPlanOption plan;
  final String interval;
  final NumberFormat currency;
  @override
  Widget build(BuildContext context) {
    final price = plan.priceFor(interval);
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: _SectionCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [Expanded(child: Text(plan.name, style: const TextStyle(color: AppColors.roxo, fontSize: 18, fontWeight: FontWeight.w800))), if (plan.isShared) const _Badge(label: 'Compartilhável')]), const SizedBox(height: 8), Text(plan.unlimited ? 'Capacidade ilimitada' : 'Até ${_MemberUsageRow._bytes(plan.capacityBytes!)}', style: const TextStyle(color: AppColors.textoSuave)), Text(plan.isShared ? 'Até ${plan.maxMembers} participantes, incluindo o titular' : 'Uso individual', style: const TextStyle(color: AppColors.textoSuave)), const SizedBox(height: 10), Text(price == null ? 'Preço indisponível' : '${currency.format(price / 100)} / ${interval == 'month' ? 'mês' : 'ano'}', style: const TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w800)), const SizedBox(height: 6), const Text('Mesmas funcionalidades em todos os planos.', style: TextStyle(fontSize: 12, color: AppColors.textoSuave))])));
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => DecoratedBox(decoration: BoxDecoration(color: AppColors.fundo, borderRadius: BorderRadius.circular(20)), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5), child: Text(label, style: const TextStyle(color: AppColors.roxo, fontSize: 11, fontWeight: FontWeight.w700))));
}

class _UnlimitedBanner extends StatelessWidget {
  const _UnlimitedBanner();
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: const Color(0xFFEAF2ED), borderRadius: BorderRadius.circular(12)), child: const Row(children: [Icon(Icons.all_inclusive, color: AppColors.verdeApoio), SizedBox(width: 10), Expanded(child: Text('Seu espaço não possui limite de armazenamento.', style: TextStyle(color: AppColors.verdeApoio, fontWeight: FontWeight.w700)))]));
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: const Color(0xFFFFF7E5), borderRadius: BorderRadius.circular(12)), child: Text(text, style: const TextStyle(color: AppColors.roxo, fontSize: 12)));
}

class BillingPreservationBanner extends StatelessWidget {
  const BillingPreservationBanner({required this.notice, this.onOpen, super.key});
  final BillingPreservationNotice notice;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final capacity = notice.capacityBytes == null
        ? 'ilimitada'
        : _MemberUsageRow._bytes(notice.capacityBytes!);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7E5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFEBD49B)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(children: [
            Icon(Icons.info_outline, color: AppColors.dourado),
            SizedBox(width: 8),
            Expanded(child: Text('Período de preservação', style: TextStyle(color: AppColors.roxo, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 8),
          Text(
            'Seu conteúdo continua preservado. Você tem ${notice.daysRemaining} dias para organizar o acesso dentro da capacidade de $capacity.',
            style: const TextStyle(color: AppColors.roxo),
          ),
          const SizedBox(height: 6),
          Text(
            'Consumo atual: ${_MemberUsageRow._bytes(notice.consumptionBytes)}. Nenhum conteúdo será apagado automaticamente.',
            style: const TextStyle(color: AppColors.textoSuave, fontSize: 12),
          ),
          if (onOpen != null) ...[
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: onOpen, icon: const Icon(Icons.auto_stories_outlined), label: const Text('Gerenciar memórias preservadas'))),
          ],
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(28), child: Text(message, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textoSuave))));
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(message, textAlign: TextAlign.center), const SizedBox(height: 16), OutlinedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Tentar novamente'))])));
}
