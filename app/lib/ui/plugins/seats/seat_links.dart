// The plugin seats' way in: an occupant's own page when it can be a native
// form or an island at page size. DeepOne has no web client, so a seat with
// neither draws nothing instead of a dead 「在网页版打开」.

import 'package:dsh_client/dsh_client.dart' show PluginBundle;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/seams/seams.dart';
import '../../web/web_target.dart';
import 'plugin_seat_page.dart';

/// The installed bundle named [package], if listed.
PluginBundle? seatBundleOf(List<PluginBundle>? bundles, String package) =>
    bundles?.where((b) => b.name == package).firstOrNull;

/// What to call [o]: its registered label, else its bundle's title, else the
/// package name.
String seatOccupantTitle(SlotOccupant o, {PluginBundle? bundle}) {
  final label = o.label?.trim();
  if (label != null && label.isNotEmpty) return label;
  return bundle?.title() ?? o.package;
}

/// What to call [o] where the app lists it: its label, else the label of
/// the entry that names it in DSH Web (a panel's sidebar entry, a tab's
/// title; the `main` or tab body itself is registered without one), else
/// its bundle's title, else the package name.
String seatEntryTitle(SlotOccupant o, {SeatInventory? inventory, PluginBundle? bundle}) {
  final label = o.label?.trim();
  if (label != null && label.isNotEmpty) return label;
  final named = switch (o.slot) {
    Slots.main => Slots.panelList,
    Slots.rightPaneTab => Slots.rightPaneTabTitle,
    _ => null,
  };
  if (named != null && inventory != null) {
    final entries = [
      for (final e in inventory.occupantsFor(named, package: o.package))
        if (e.label?.trim().isNotEmpty ?? false) e,
    ];
    final entry = entries.where((e) => e.cell == o.cell).firstOrNull ?? (entries.length == 1 ? entries.single : null);
    if (entry != null) return entry.label!.trim();
  }
  return seatOccupantTitle(o, bundle: bundle);
}

/// A config occupant's row title: 「设置」, or the row's own name for one of
/// several rows (`plugins.row.config`).
String seatConfigTitle(SlotOccupant o, {PluginBundle? bundle}) {
  if (o.slot != Slots.rowConfig) return appL10n.commonSettings;
  final row = o.cell.substring(o.cell.lastIndexOf('#') + 1);
  return bundle?.rows.where((r) => r.rowId == row).firstOrNull?.meta?.title?.resolve() ?? appL10n.commonSettings;
}

/// Where [o] lands in DSH Web. The open bridge (`assets/web/dsh_web_open.js`)
/// opens a settings section by its registered names (not its bundle title).
/// Third-party panels and tabs still land one step short.
DshWebTarget seatWebTarget(SlotOccupant o, {String? sessionId, PluginBundle? bundle, List<String> labels = const []}) {
  switch (o.slot) {
    case Slots.settingsSection:
      if (o.cell.isEmpty) return const DshWebTarget(settings: DshWebSettings.general);
      return DshWebTarget(settingsSection: o.cell, settingsPackage: o.package, settingsLabels: [?o.label, ...labels]);
    case Slots.generalItem:
      return const DshWebTarget(settings: DshWebSettings.general);
    case Slots.settingsPluginsTab:
      return const DshWebTarget(settings: DshWebSettings.plugins);
    case Slots.sidebarFooter:
      return const DshWebTarget(sidebar: true);
    case Slots.bundleConfig || Slots.rowConfig || Slots.pluginDetailSection:
      // The plugin's card on the Plugins page, by any of its names.
      return DshWebTarget(pluginItem: [...?bundle?.meta?.title?.all, o.package]);
    case Slots.main || Slots.panelList:
      final panel = DshWebPanel.values.where((p) => p.key == o.cell).firstOrNull;
      return panel == null ? const DshWebTarget(sidebar: true) : DshWebTarget(panel: panel);
    case Slots.cordisView:
      return DshWebTarget(sessionId: sessionId, panel: DshWebPanel.cordis);
  }
  return DshWebTarget(sessionId: sessionId);
}

/// How a row leads into an occupant. Null: this seat has no page in the app
/// (it used to leave for DSH Web), so the caller draws no row.
@immutable
class SeatRowEntry {
  const SeatRowEntry({required this.open});

  final void Function(BuildContext context) open;
}

/// A row's way into [item] (from a [SeatPlacement.row] seat): the occupant's
/// own page when it can be a native form or an island at page size, else
/// null. Call from a build: it watches the page's plan.
SeatRowEntry? seatRowEntry(WidgetRef ref, SeatContext seat, SeatItem item, {required String title}) {
  final o = item.occupant;
  final page = SeatRequest(
    slot: o.slot,
    placement: SeatPlacement.page,
    sessionId: seat.sessionId,
    package: o.package,
    cell: o.cell,
  );
  final paged = ref
      .watch(seatPlanProvider(page))
      .visible
      .any((i) => i.mode == SeatMode.island || i.mode == SeatMode.native);
  if (!paged) return null;
  return SeatRowEntry(
    open: (context) => Navigator.of(context).push(PluginSeatPage.route(title: title, request: page)),
  );
}

/// The seats' former "open in DSH Web" entry. DeepOne has no web client:
/// nothing is drawn.
class SeatWebLink extends ConsumerWidget {
  const SeatWebLink({super.key, required this.seat, required this.item});

  final SeatContext seat;
  final SeatItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
