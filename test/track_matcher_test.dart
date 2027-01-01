import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:opera_lyrics/library/libretto.dart';
import 'package:opera_lyrics/library/libretto_parser.dart';
import 'package:opera_lyrics/listen/track_matcher.dart';

void main() {
  final libretti = [
    for (final f in Directory(
      'assets/libretti',
    ).listSync().whereType<File>().where((f) => f.path.endsWith('.txt')))
      parseLibretto(
        f.uri.pathSegments.last.replaceAll('.txt', ''),
        f.readAsStringSync(),
      ),
  ];
  final byId = {for (final l in libretti) l.id: l};
  final matcher = TrackMatcher(libretti);

  String verseAt(TrackMatch m) {
    final l = m.line!;
    return byId[m.libretto.id]!
        .acts[l.act]
        .numbers[l.number]
        .lines[l.line]
        .text;
  }

  test('normalize drops case, accents and punctuation', () {
    expect(normalize("Libiam ne' lieti calici!"), 'libiam ne lieti calici');
    expect(normalize('La donna è mobile'), 'la donna e mobile');
    expect(normalize('Toréador, en garde'), 'toreador en garde');
  });

  test('similar words', () {
    expect(sameWord('libiamo', 'libiam'), isTrue);
    expect(sameWord('core', 'cor'), isTrue);
    expect(sameWord('lascieremo', 'lasceremo'), isTrue);
    expect(sameWord('casta', 'costa'), isFalse);
  });

  test('reads the act', () {
    final traviata = byId['verdi-la-traviata']!;
    expect(actOf('La traviata, Act I: Brindisi', traviata), 0);
    expect(actOf('Atto secondo - Di Provenza', traviata), 1);
    expect(actOf('La traviata / Act 3 - Addio del passato', traviata), 2);
    expect(actOf('Akt III: Addio', traviata), 2);
    expect(actOf('Preludio', traviata), isNull);
    final mefistofele = byId['boito-mefistofele']!;
    expect(actOf('Mefistofele: Prologo in cielo', mefistofele), 0);
    expect(actOf('Mefistofele, Act I: Dai campi', mefistofele), 1);
  });

  test('takes the quoted words out of a title', () {
    expect(
      incipitsOf(
        'La traviata, Act I: "Libiamo ne\' lieti calici" (Alfredo, Chorus)',
        ['la traviata', 'traviata'],
      ).first,
      'libiamo ne lieti calici',
    );
    expect(
      incipitsOf('Rigoletto, Act III: Canzone. La donna è mobile', [
        'rigoletto',
      ]),
      contains('la donna e mobile'),
    );
  });

  // Titles written in the styles record labels use on streaming services
  // (written by hand for the test, not copied from a service): opera,
  // act, kind of piece, the first words, the singers in brackets.
  final cases = <(TrackInfo, String, String)>[
    (
      const TrackInfo(
        title:
            'La traviata, Act I: "Libiamo ne\' lieti calici" '
            '(Alfredo, Violetta, Chorus)',
        artist: 'Giuseppe Verdi, Anna Netrebko',
      ),
      'verdi-la-traviata',
      "Libiam ne' lieti calici",
    ),
    (
      const TrackInfo(
        title: 'Verdi: La traviata / Act 1 - "Sempre libera degg\'io"',
        artist: 'Maria Callas',
      ),
      'verdi-la-traviata',
      "Sempre libera degg'io",
    ),
    (
      const TrackInfo(
        title: 'Act II: Di Provenza il mar, il suol',
        album: 'Verdi: La Traviata',
        artist: 'Giuseppe Verdi',
      ),
      'verdi-la-traviata',
      'Di Provenza il mare, il suol - chi dal cor ti cancellò?',
    ),
    (
      const TrackInfo(
        title: 'Rigoletto, Act III: La donna è mobile (Duca)',
        artist: 'Luciano Pavarotti',
      ),
      'verdi-rigoletto',
      'La donna è mobile',
    ),
    (
      const TrackInfo(
        title: 'Rigoletto / Act 1: "Caro nome che il mio cor"',
        artist: 'Giuseppe Verdi',
      ),
      'verdi-rigoletto',
      'Caro nome che il mio cor',
    ),
    (
      const TrackInfo(
        title: 'La bohème: Act I - "Che gelida manina"',
        artist: 'Giacomo Puccini, Luciano Pavarotti',
      ),
      'puccini-la-boheme',
      'Che gelida manina,',
    ),
    (
      const TrackInfo(
        title: 'La Bohème, SC 67, Act I: "Sì. Mi chiamano Mimì"',
        artist: 'Giacomo Puccini',
      ),
      'puccini-la-boheme',
      'Mi chiamano Mimi', // so in the first act of this edition
    ),
    (
      const TrackInfo(
        title: 'Norma, Act I: Casta Diva',
        artist: 'Vincenzo Bellini, Maria Callas',
      ),
      'bellini-norma',
      'Casta Diva, che inargenti',
    ),
    (
      const TrackInfo(
        title: 'Carmen, Act I: "L\'amour est un oiseau rebelle" (Habanera)',
        artist: 'Georges Bizet',
      ),
      'bizet-carmen',
      "L'amour est un oiseau rebelle",
    ),
    // A recital album: the opera is not named anywhere.
    (
      const TrackInfo(
        title: 'Casta diva, che inargenti',
        artist: 'Maria Callas',
        album: 'The Very Best of Callas',
      ),
      'bellini-norma',
      'Casta Diva, che inargenti',
    ),
  ];

  for (final (track, id, verse) in cases) {
    test('finds ${track.title}', () {
      final found = matcher.match(track);
      expect(found, isNotEmpty);
      final best = found.first;
      expect(best.libretto.id, id, reason: found.join('\n'));
      expect(best.line, isNotNull, reason: found.join('\n'));
      expect(verseAt(best), verse, reason: found.join('\n'));
    });
  }

  test('an overture finds the opera and no verse', () {
    final found = matcher.match(
      const TrackInfo(title: 'La traviata: Preludio', artist: 'Verdi'),
    );
    expect(found.first.libretto.id, 'verdi-la-traviata');
    expect(found.first.line, isNull);
  });

  test('the composer picks between two operas with the same title', () {
    final rossini = matcher.match(
      const TrackInfo(
        title: 'Il barbiere di Siviglia, Act I: Largo al factotum',
        artist: 'Gioachino Rossini',
      ),
    );
    expect(rossini.first.libretto.id, 'rossini-il-barbiere-di-siviglia');
    final verdi = matcher.match(
      const TrackInfo(title: 'Otello: Act IV', artist: 'Giuseppe Verdi'),
    );
    expect(verdi.first.libretto.id, 'verdi-otello');
  });

  // Every libretto: a title made of the opera, the act and the first words
  // of a verse finds that verse (or one with the same words).
  test('every libretto finds its own verses', () {
    final random = Random(7);
    var tried = 0, right = 0;
    final misses = <String>[];
    for (final l in libretti) {
      final verses = <(int, String)>[];
      for (var a = 0; a < l.acts.length; a++) {
        for (final n in l.acts[a].numbers) {
          for (final x in n.lines) {
            if (x.kind == LineKind.verse &&
                normalize(x.text).split(' ').length >= 4) {
              verses.add((a, x.text));
            }
          }
        }
      }
      for (var k = 0; k < 5 && verses.isNotEmpty; k++) {
        final (act, text) = verses[random.nextInt(verses.length)];
        final words = text.split(RegExp(r'\s+')).take(5).join(' ');
        final title = '${l.title}, Act ${act + 1 - _prologue(l)}: "$words"';
        final found = matcher.match(
          TrackInfo(title: title, artist: l.composer),
        );
        tried++;
        final best = found.isEmpty ? null : found.first;
        if (best != null &&
            best.libretto.id == l.id &&
            best.line != null &&
            normalize(verseAt(best))
                .startsWith(normalize(words).split(' ').take(3).join(' '))) {
          right++;
        } else {
          misses.add('$title → ${best ?? 'nothing'}');
        }
      }
    }
    // ignore: avoid_print
    print('found $right of $tried');
    expect(right / tried, greaterThan(0.95), reason: misses.join('\n'));
  });
}

int _prologue(Libretto l) =>
    normalize(l.acts.first.title).startsWith('prolog') ? 1 : 0;
