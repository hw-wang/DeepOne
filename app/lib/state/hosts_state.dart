import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'sessions_state.dart';

/// The only host the app talks to: the engine on this phone.
enum HostKind { local }

/// Identifies a host. Kept as a small value type so providers and models key
/// by host without depending on a remote-host layer.
class HostRef {
  const HostRef._(this.kind, this.id);

  static const local = HostRef._(HostKind.local, 'local');

  final HostKind kind;
  final String id;
  String? get name => null;

  bool get isLocal => true;

  String encode() => jsonEncode({'kind': kind.name, 'id': id});

  static HostRef decode(String? raw) => local;

  @override
  bool operator ==(Object other) => other is HostRef && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => 'HostRef(${kind.name}:$id)';
}

/// Chat-header label for a connection: always this phone.
String hostLabel(HostKind kind, String? name) => appL10n.commonThisPhone;

/// Which host the chat, session list and new chats use: always 本机.
class ActiveHostController extends Notifier<HostRef> {
  static const prefsKey = 'active_host';

  @override
  HostRef build() => HostRef.local;

  Future<void> get ready async {}

  /// Switches hosts. Only 本机 exists; a switch clears the open conversation.
  void select(HostRef host) {
    if (host == state) return;
    state = HostRef.local;
    ref.read(currentSessionProvider.notifier).select(null);
  }

  /// Hosts matching [gone] no longer exist: leave 本机.
  Future<void> forget(bool Function(HostRef host) gone) async {
    if (gone(state)) select(HostRef.local);
  }
}

final activeHostProvider = NotifierProvider<ActiveHostController, HostRef>(ActiveHostController.new);
