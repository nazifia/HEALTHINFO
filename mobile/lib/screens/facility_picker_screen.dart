import 'dart:async';

import 'package:flutter/material.dart';

import '../main.dart';
import '../config.dart';
import '../core/theme/enhanced_theme.dart';
import '../shared/widgets/empty_state.dart';
import '../shared/widgets/glass_card.dart';
import '../shared/widgets/skeleton_cards.dart';
import '../shared/widgets/snack.dart';

/// Where an independent prescriber is writing.
///
/// Their licence covers a state; a prescription belongs to one facility inside
/// it. The list comes from /api/tenants/prescribing/ and so does the fence:
/// picking here only sets the X-Tenant-ID header every later call carries, and
/// the server checks the state on their row again on every write.
///
/// A state holds every hospital and pharmacy in it, so the list is searched on
/// the server (name, address or LGA) and narrowable to one kind — same as the
/// web picker — rather than making a prescriber scroll a wall of cards.
class FacilityPickerScreen extends StatefulWidget {
  const FacilityPickerScreen({super.key});

  @override
  State<FacilityPickerScreen> createState() => _FacilityPickerScreenState();
}

class _FacilityPickerScreenState extends State<FacilityPickerScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  late Future<List<dynamic>> _future;
  // '' = all, 'hospital' or 'pharmacy'.
  String _kind = '';
  // Named in the empty state: "none in Lagos" says what to fix, "none" doesn't.
  String _state = 'your state';

  @override
  void initState() {
    super.initState();
    _future = _load();
    api.me().then((u) {
      final name = u?['jurisdiction_name'];
      if (mounted && name != null) setState(() => _state = '$name');
    });
    // The list is one state's facilities: re-read it when the seat changes
    // what it is working as, the same way every other scoped screen does.
    tenantChanged.addListener(_onTenantChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    tenantChanged.removeListener(_onTenantChanged);
    super.dispose();
  }

  void _onTenantChanged() {
    if (mounted) setState(() => _future = _load());
  }

  Future<List<dynamic>> _load() {
    final q = _query.text.trim();
    final params = <String, String>{
      if (q.isNotEmpty) 'search': q,
      if (_kind.isNotEmpty) 'kind': _kind,
    };
    return api.prescribingFacilities(params.isEmpty ? null : params);
  }

  void _reload() => setState(() {
        _future = _load();
      });

  void _onSearch() {
    setState(() {}); // the clear button follows the text before the fetch lands
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _reload();
    });
  }

  void _setKind(String kind) {
    if (_kind == kind) return;
    _debounce?.cancel();
    setState(() {
      _kind = kind;
      _future = _load();
    });
  }

  void _clearSearch() {
    _query.clear();
    _debounce?.cancel();
    _reload();
  }

  Future<void> _pick(Map<String, dynamic> t) async {
    await setTenant('${t['slug']}', name: '${t['name']}');
    // The cached row carries the seat's tenant and its idle timeout; both are
    // the facility's now.
    api.forgetMe();
    if (!mounted) return;
    showSuccess(context, 'Prescribing under ${t['name']}.');
  }

  Future<void> _clear() async {
    await setTenant('');
    api.forgetMe();
    if (!mounted) return;
    showSuccess(context, 'Pick a facility before writing.');
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.text.trim().isNotEmpty || _kind.isNotEmpty;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            children: [
              GlassCard(
                borderRadius: 16,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    Icon(Icons.search,
                        color: EnhancedTheme.primaryTeal.withValues(alpha: 0.8),
                        size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _query,
                        onChanged: (_) => _onSearch(),
                        textInputAction: TextInputAction.search,
                        decoration: const InputDecoration(
                          hintText: 'Search hospital or pharmacy…',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                    if (_query.text.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        tooltip: 'Clear search',
                        onPressed: _clearSearch,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final entry in const {
                      '': 'All',
                      'hospital': 'Hospitals',
                      'pharmacy': 'Pharmacies',
                    }.entries) ...[
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: _kind == entry.key,
                        onSelected: (_) => _setKind(entry.key),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              _reload();
              await _future;
            },
            child: FutureBuilder<List<dynamic>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const SkeletonCards(cards: 4);
                }
                if (snap.hasError) {
                  return ListView(
                    children: [
                      const SizedBox(height: 80),
                      EmptyState(
                        icon: Icons.error_outline,
                        title: 'Could not load your facilities',
                        message: '${snap.error}',
                        color: EnhancedTheme.errorRed,
                      ),
                    ],
                  );
                }
                final rows = snap.data!.cast<Map<String, dynamic>>();
                final q = _query.text.trim();
                final kindLabel = switch (_kind) {
                  'hospital' => 'hospital',
                  'pharmacy' => 'pharmacy',
                  _ => 'hospital or pharmacy',
                };
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  children: [
                    const _Explainer(),
                    if (tenantSlug.isNotEmpty)
                      GlassCard(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_outline, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Writing under $tenantLabel',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            TextButton(
                                onPressed: _clear, child: const Text('Clear')),
                          ],
                        ),
                      ),
                    if (rows.isEmpty)
                      EmptyState(
                        icon: searching
                            ? Icons.search_off
                            : Icons.apartment_outlined,
                        title: searching
                            ? 'No matching facility'
                            : 'No facility open to you yet',
                        message: searching
                            ? q.isNotEmpty
                                ? 'No $kindLabel in $_state matches "$q". '
                                    'Try another name, address or local government.'
                                : 'No $kindLabel is open to you in $_state. '
                                    'Try All or another kind.'
                            : 'No approved facility is placed in $_state. Ask the '
                                'platform admin to approve the facility you work '
                                'with and set its local government to one in '
                                '$_state.',
                        boxed: true,
                      )
                    else
                      for (final t in rows)
                        GlassCard(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(4),
                          onTap: () => _pick(t),
                          child: ListTile(
                            leading: Icon(
                              t['kind'] == 'pharmacy'
                                  ? Icons.local_pharmacy_outlined
                                  : Icons.local_hospital_outlined,
                            ),
                            title: Text('${t['name']}'),
                            subtitle: Text([
                              '${t['kind']}',
                              if ('${t['jurisdiction_name'] ?? ''}'.isNotEmpty)
                                '${t['jurisdiction_name']}',
                              if ('${t['address'] ?? ''}'.isNotEmpty)
                                '${t['address']}',
                            ].join(' · ')),
                            trailing: '${t['slug']}' == tenantSlug
                                ? const Icon(Icons.check, size: 20)
                                : const Icon(Icons.chevron_right, size: 20),
                            onTap: () => _pick(t),
                          ),
                        ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Explainer extends StatelessWidget {
  const _Explainer();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          'Your licence covers the whole state, but a prescription belongs to '
          'one facility. Pick the one you are working in — you can change it '
          'at any time.',
          style: TextStyle(color: context.subLabelColor),
        ),
      );
}
