import 'package:flutter_test/flutter_test.dart';
import 'package:thulla_game/main.dart';

void main() {
  test('engine completes games 2-8 players', () {
    var games = 0;
    for (var n = 2; n <= 8; n++) {
      for (var i = 0; i < 100; i++) {
        final g = startGame([
          for (var k = 0; k < n; k++) {'id': 'p$k', 'name': 'P$k'}
        ]);
        var guard = 0;
        while (g.status == 'playing' && guard++ < 1000) {
          final tp = g.players[g.turn];
          final legal = legalCards(g, tp.id);
          expect(legal, isNotEmpty);
          playCard(g, tp.id, botChoose(g, tp.id, 'hard'));
        }
        expect(g.bhabhi, isNotNull);
        games++;
      }
    }
    expect(games, 700);
  });
  test('pin hash matches web format', () {
    expect(pinHash('1234').length, 64);
  });
}
