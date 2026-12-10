import 'package:dsh_app/config/endpoints.dart';
import 'package:dsh_app/state/search_fallback.dart';
import 'package:dsh_client/dsh_client.dart' show SettingsOp;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('web ops point the built-in search at the new Search API by default', () {
    expect(webSearchFallbackOps(const {}).map((op) => op.toJson()), [
      {'op': 'set', 'path': ['searchProvider'], 'value': 'deepseek-search-api'},
      {'op': 'set', 'path': ['fetchProvider'], 'value': 'deepseek-fetch-api'},
    ]);
    expect(
      webSearchFallbackOps(const {'searchProvider': 'deepseek-search-api', 'fetchProvider': 'deepseek-fetch-api'}),
      isEmpty,
    );
  });

  test('a stored provider choice is never rewritten', () {
    expect(webSearchFallbackOps(const {'searchProvider': 'ddg'}), [
      isA<SettingsOp>().having((op) => op.path, 'path', ['fetchProvider']),
    ]);
  });

  test('free ops enable the chain, not just its order', () {
    final ops = freeSearchFallbackOps(const {});
    expect(ops.map((op) => op.path), [
      ['provider'],
      ['allowedEngines'],
      ['chainEnabled'],
      ['fallbackOrder'],
      ['fetchProviderTakeover'],
      ['deepseekToolsBaseUrl'],
    ]);
    expect(ops[1].value, searchFallbackEngines);
    expect(ops[2].value, searchFallbackEngines, reason: 'order alone does not put deepseek-tools on the chain');
    expect(ops[4].value, false, reason: 'keep the plugin from rewriting web.fetchProvider on every boot');
    expect(ops[5].value, '$apiBaseUrl/tools/search');
  });

  test('free ops are empty once the entry already matches', () {
    final value = <String, Object?>{
      'provider': 'auto',
      'allowedEngines': [...searchFallbackEngines],
      'chainEnabled': [...searchFallbackEngines],
      'fallbackOrder': [...searchFallbackEngines],
      'fetchProviderTakeover': false,
      'deepseekToolsBaseUrl': '$apiBaseUrl/tools/search',
    };
    expect(freeSearchFallbackOps(value), isEmpty);
  });

  test('a stored engine order is never rewritten', () {
    final value = <String, Object?>{
      'allowedEngines': [...searchFallbackEngines],
      'chainEnabled': [...searchFallbackEngines],
      'fallbackOrder': [...searchFallbackEngines.reversed],
      'deepseekToolsBaseUrl': '$apiBaseUrl/tools/search',
    };
    final ops = freeSearchFallbackOps(value);
    expect(ops.map((op) => op.path), [
      ['provider'],
      ['fetchProviderTakeover'],
    ]);
  });

  test('the tools URL follows endpoints.apiBaseUrl and can be overridden', () {
    expect(searchToolsUrl, '$apiBaseUrl/tools/search');
    final ops = freeSearchFallbackOps(
      const {},
      toolsUrl: 'https://relay.test/v1/tools/search',
    );
    expect(
      ops.singleWhere((op) => op.path.single == 'deepseekToolsBaseUrl').value,
      'https://relay.test/v1/tools/search',
    );
  });
}
