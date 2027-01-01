import 'dart:math' as math;

import '../library/libretto.dart';

/// What a music player says is playing: the fields that Android's media
/// session (and the PC's media controls) publish for the current track.
class TrackInfo {
  const TrackInfo({required this.title, this.artist = '', this.album = ''});

  final String title;
  final String artist;
  final String album;

  @override
  String toString() => '$title | $artist | $album';
}

/// One guess of where a track is in the libretti.
class TrackMatch {
  const TrackMatch({
    required this.libretto,
    required this.operaScore,
    this.act,
    this.line,
    this.lineScore = 0,
    this.incipit = '',
  });

  final Libretto libretto;

  /// How sure the opera is, from 0 to 1.
  final double operaScore;

  /// The act the track names or the found line is in, counted from 0.
  final int? act;

  /// The verse the track starts with, when its title quotes one.
  final LineId? line;

  /// How well [incipit] matches the text at [line], from 0 to 1.
  final double lineScore;

  /// The words of the title that were looked up in the text.
  final String incipit;

  /// Both together: what the list of guesses is sorted by.
  double get score => line == null ? operaScore * 0.5 : operaScore * lineScore;

  @override
  String toString() =>
      '${libretto.id} act=$act line=$line '
      'opera=${operaScore.toStringAsFixed(2)} '
      'line=${lineScore.toStringAsFixed(2)} "$incipit"';
}

/// Finds which opera, act and verse a track is, from its title, artist and
/// album alone: recordings of complete operas usually have titles such as
/// `La traviata, Act I: "Libiam ne' lieti calici" (Alfredo, Violetta)`.
///
/// It works in three steps: find the opera (its title in the track's title
/// or album, the composer among the artists), read the act ("Act I",
/// "Atto secondo", "Acte 3"), then look for the quoted words among the
/// verses. When no opera is named, as on a recital album, the words are
/// looked for in every libretto.
class TrackMatcher {
  TrackMatcher(List<Libretto> libretti)
    : _operas = [for (final l in libretti) _Opera(l)];

  final List<_Opera> _operas;

  /// The best guesses, best first; empty when nothing fits. The app opens
  /// the first one when its [TrackMatch.score] is high, otherwise it lets
  /// the user pick.
  List<TrackMatch> match(TrackInfo track, {int max = 5}) {
    final title = normalize(track.title);
    final album = normalize(track.album);
    final artist = normalize(track.artist);

    final found = <(_Opera, double)>[];
    for (final o in _operas) {
      final s = o.score(title, album, artist);
      if (s > 0) found.add((o, s));
    }
    found.sort((a, b) => b.$2.compareTo(a.$2));

    final incipits = incipitsOf(track.title, [
      for (final f in found.take(3)) ...f.$1.names,
    ]);

    final results = <TrackMatch>[];
    if (found.isNotEmpty) {
      final best = found.first.$2;
      for (final (opera, s) in found.where((f) => f.$2 >= best - 0.25)) {
        final act = actOf(track.title, opera.libretto);
        results.add(opera.find(incipits, s, act));
      }
    }
    // No opera named, or the named one has no such words: a recital album,
    // or a title we do not know in that language.
    if (incipits.isNotEmpty &&
        (results.isEmpty || results.every((r) => r.lineScore < 0.75))) {
      for (final o in _operas) {
        final m = o.find(incipits, 0.6, null);
        if (m.lineScore >= 0.8) results.add(m);
      }
    }
    results.sort((a, b) => b.score.compareTo(a.score));
    final seen = <String>{};
    return [
      for (final r in results)
        if (seen.add('${r.libretto.id} ${r.line}')) r,
    ].take(max).toList();
  }
}

class _Opera {
  _Opera(this.libretto)
    : names = _namesOf(libretto),
      surname = normalize(libretto.composerSurname) {
    for (var a = 0; a < libretto.acts.length; a++) {
      final numbers = libretto.acts[a].numbers;
      for (var n = 0; n < numbers.length; n++) {
        final lines = numbers[n].lines;
        for (var l = 0; l < lines.length; l++) {
          if (lines[l].kind != LineKind.verse) continue;
          final words = normalize(lines[l].text).split(' ');
          if (words.first.isEmpty) continue;
          _verses.add(_Verse(LineId(a, n, l), a, words));
        }
      }
    }
  }

  final Libretto libretto;

  /// The title and its other usual names, normalised.
  final List<String> names;
  final String surname;
  final _verses = <_Verse>[];

  /// 1 when the title is in the track's title, a bit less when it is only
  /// in the album; the composer adds to it, and on its own is not enough.
  double score(String title, String album, String artist) {
    var s = 0.0;
    for (final name in names) {
      if (_hasPhrase(title, name)) {
        s = math.max(s, 0.8);
      } else if (_hasPhrase(album, name)) {
        s = math.max(s, 0.7);
      }
    }
    if (s == 0) return 0;
    if (surname.isNotEmpty &&
        (_hasPhrase(artist, surname) ||
            _hasPhrase(album, surname) ||
            _hasPhrase(title, surname))) {
      s += 0.2;
    }
    return s;
  }

  /// The verse that [incipits] best match, in [act] if it is known.
  TrackMatch find(List<String> incipits, double operaScore, int? act) {
    _Verse? best;
    var bestScore = 0.0;
    var bestIncipit = '';
    for (final incipit in incipits) {
      final words = incipit.split(' ');
      for (var i = 0; i < _verses.length; i++) {
        final v = _verses[i];
        if (act != null && v.act != act) continue;
        // The quoted words may run over into the next verses.
        final text = <String>[...v.words];
        for (var j = i + 1; j < _verses.length && text.length < 20; j++) {
          text.addAll(_verses[j].words);
        }
        final s = similarity(words, text);
        if (s > bestScore + 0.001) {
          best = v;
          bestScore = s;
          bestIncipit = incipit;
        }
      }
    }
    if (best == null || bestScore < 0.5) {
      return TrackMatch(libretto: libretto, operaScore: operaScore, act: act);
    }
    return TrackMatch(
      libretto: libretto,
      operaScore: operaScore,
      act: best.act,
      line: best.id,
      lineScore: bestScore,
      incipit: bestIncipit,
    );
  }
}

class _Verse {
  _Verse(this.id, this.act, this.words);
  final LineId id;
  final int act;
  final List<String> words;
}

/// Titles of the operas in the catalogue as record labels often print
/// them in English, French or German. Only titles that differ from the
/// Italian (or original) one need to be here.
const otherTitles = <String, List<String>>{
  'mozart-le-nozze-di-figaro': ['the marriage of figaro', 'figaros hochzeit'],
  'rossini-il-barbiere-di-siviglia': [
    'the barber of seville',
    'barbiere',
    'der barbier von sevilla',
  ],
  'paisiello-il-barbiere-di-siviglia': ['the barber of seville'],
  'donizetti-l-elisir-d-amore': ['the elixir of love', 'elisir d amore'],
  'donizetti-la-figlia-del-reggimento': [
    'la fille du regiment',
    'the daughter of the regiment',
  ],
  'verdi-la-forza-del-destino': ['the force of destiny'],
  'verdi-un-ballo-in-maschera': ['a masked ball', 'ballo in maschera'],
  'verdi-i-vespri-siciliani': [
    'les vepres siciliennes',
    'the sicilian vespers',
  ],
  'verdi-don-carlo': ['don carlos'],
  'verdi-il-trovatore': ['trovatore'],
  'verdi-la-traviata': ['traviata'],
  'puccini-la-boheme': ['boheme'],
  'rossini-guglielmo-tell': ['guillaume tell', 'william tell', 'wilhelm tell'],
  'rossini-la-gazza-ladra': ['the thieving magpie', 'die diebische elster'],
  'rossini-l-italiana-in-algeri': ['italiana in algeri'],
  'rossini-la-cenerentola': ['cenerentola', 'cinderella'],
  'gluck-orfeo-ed-euridice': ['orphee et eurydice', 'orfeo'],
  'offenbach-les-contes-d-hoffmann': [
    'the tales of hoffmann',
    'hoffmanns erzahlungen',
  ],
  'leoncavallo-pagliacci': ['i pagliacci'],
  'cimarosa-il-matrimonio-segreto': ['matrimonio segreto'],
  'bellini-i-capuleti-e-i-montecchi': ['capuleti e montecchi'],
  'bellini-la-sonnambula': ['sonnambula'],
  'bellini-i-puritani': ['puritani'],
  'donizetti-lucia-di-lammermoor': ['lucia'],
  'verdi-i-due-foscari': ['due foscari'],
  'verdi-i-masnadieri': ['masnadieri'],
  'verdi-i-lombardi': ['i lombardi alla prima crociata', 'lombardi'],
};

List<String> _namesOf(Libretto l) {
  final names = <String>{normalize(l.title)};
  // "Simon Boccanegra (1881)" or "Mefistofele, versione 1868": the words
  // before a bracket or comma are the title too.
  final short = l.title.split(RegExp(r'[(,]')).first;
  names.add(normalize(short));
  names.addAll(otherTitles[l.id] ?? const []);
  names.removeWhere((n) => n.length < 4);
  return names.toList();
}

/// Lower case, without accents or punctuation, one space between words:
/// `"Libiam ne' lieti calici!"` → `libiam ne lieti calici`.
String normalize(String s) {
  final out = StringBuffer();
  for (final rune in s.toLowerCase().runes) {
    final c = String.fromCharCode(rune);
    final plain = _accents[c];
    if (plain != null) {
      out.write(plain);
    } else if (RegExp(r'[a-z0-9]').hasMatch(c)) {
      out.write(c);
    } else {
      out.write(' ');
    }
  }
  return out.toString().trim().split(RegExp(r'\s+')).join(' ');
}

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', //
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', //
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', //
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', //
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', //
  'ç': 'c', 'ñ': 'n', 'œ': 'oe', 'æ': 'ae', 'ß': 'ss', 'ÿ': 'y',
};

/// Whether the words of [phrase] are in [text] one after the other.
bool _hasPhrase(String text, String phrase) =>
    phrase.isNotEmpty && ' $text '.contains(' $phrase ');

/// How much of [words] is found, in order, at the start of [text]: 1 when
/// every word is there. Words may differ by a letter or be cut short
/// (`libiamo` and `libiam`, `core` and `cor`), because old printed
/// libretti and record labels spell them differently.
double similarity(List<String> words, List<String> text) {
  if (words.isEmpty || text.isEmpty) return 0;
  // Only the start of the text counts: the title quotes the first words.
  final t = text.take(words.length + 3).toList();
  // Longest common subsequence of words, with a fuzzy equality.
  final prev = List<int>.filled(t.length + 1, 0);
  final cur = List<int>.filled(t.length + 1, 0);
  for (final w in words) {
    for (var j = 1; j <= t.length; j++) {
      cur[j] = sameWord(w, t[j - 1])
          ? prev[j - 1] + 1
          : math.max(prev[j], cur[j - 1]);
    }
    prev.setAll(0, cur);
  }
  var s = prev[t.length] / words.length;
  // The first word must be the first word: "Casta diva" is not any verse
  // that has "casta" and "diva" somewhere.
  if (!sameWord(words.first, t.first)) s *= 0.7;
  return s;
}

bool sameWord(String a, String b) {
  if (a == b) return true;
  if (a.length < 3 || b.length < 3) return false;
  if (a.startsWith(b) || b.startsWith(a)) {
    return math.min(a.length, b.length) >= 3 &&
        (a.length - b.length).abs() <= 2;
  }
  return a.length >= 6 && b.length >= 6 && _oneEdit(a, b);
}

bool _oneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0, j = 0, edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) return false;
    if (a.length > b.length) {
      i++;
    } else if (b.length > a.length) {
      j++;
    } else {
      i++;
      j++;
    }
  }
  return edits + (a.length - i) + (b.length - j) <= 1;
}

/// The act a track title names, as an index into [libretto]'s acts, or
/// null. "Act I", "Act 2", "Atto secondo", "Acte III", "Akt 1", "Quadro
/// terzo" all count; so does "Prologue" when the libretto has one.
int? actOf(String title, Libretto libretto) {
  final t = normalize(title);
  final hasPrologue =
      libretto.acts.isNotEmpty &&
      normalize(libretto.acts.first.title).startsWith('prolog');
  if (RegExp(r'\b(prologo|prologue|prolog)\b').hasMatch(t)) {
    return hasPrologue ? 0 : null;
  }
  final m = RegExp(
    r'\b(act|acts|atto|acte|akt|aufzug|quadro|tableau|parte|part)\s+'
    r'([a-z0-9]+)\b',
  ).firstMatch(t);
  if (m == null) return null;
  final n = _ordinal(m.group(2)!);
  if (n == null) return null;
  final i = n - 1 + (hasPrologue ? 1 : 0);
  return i >= 0 && i < libretto.acts.length ? i : null;
}

int? _ordinal(String w) {
  final n = int.tryParse(w);
  if (n != null) return n;
  const roman = {'i': 1, 'ii': 2, 'iii': 3, 'iv': 4, 'v': 5, 'vi': 6};
  const words = {
    'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, //
    'primo': 1, 'secondo': 2, 'terzo': 3, 'quarto': 4, 'quinto': 5,
    'premier': 1, 'deuxieme': 2, 'troisieme': 3, 'quatrieme': 4,
    'cinquieme': 5,
  };
  return roman[w] ?? words[w];
}

/// The parts of a track title that may quote the libretto, normalised,
/// most likely first: the words in quotation marks, then each part
/// between colons, slashes and dashes, without act numbers, names of the
/// kind of piece ("Aria", "Duetto") and the singers in brackets.
List<String> incipitsOf(String title, List<String> operaNames) {
  final found = <String>[];
  void add(String part) {
    var p = normalize(part);
    for (final name in operaNames) {
      if (_hasPhrase(p, name)) p = ' $p '.replaceFirst(' $name ', ' ').trim();
    }
    p = p.replaceAll(_actWords, ' ').replaceAll(_pieceWords, ' ');
    p = p.trim().split(RegExp(r'\s+')).join(' ');
    if (p.split(' ').length >= 2 && !found.contains(p)) found.add(p);
  }

  for (final m in RegExp(r'[“"«„]([^”"»“]+)[”"»“]').allMatches(title)) {
    add(m.group(1)!);
  }
  final noBrackets = title.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
  for (final part in noBrackets.split(RegExp(r'\s*[:/|]\s*|\s+[-–—]\s+|\. '))) {
    add(part);
  }
  return found;
}

final _actWords = RegExp(
  r'\b(act|acts|atto|acte|akt|aufzug|quadro|tableau|scena|scene|szene|'
  r'no|nr|n|num|numero|number|part|parte|prologo|prologue|prolog)'
  r'(\s+([ivx]+|[0-9]+|one|two|three|four|five|primo|secondo|terzo|'
  r'quarto|quinto|ultima|premier|deuxieme|troisieme|quatrieme|'
  r'cinquieme|prima|seconda|terza|quarta|quinta|sesta|settima|ottava))?\b',
);

final _pieceWords = RegExp(
  r'\b(recitativo|recitative|recit|aria|arietta|cavatina|cabaletta|'
  r'duetto|duet|terzetto|trio|quartetto|quartet|quintetto|sestetto|coro|'
  r'chorus|choeur|chor|finale|introduzione|introduction|stretta|romanza|'
  r'romance|preghiera|prayer|canzone|ballata|brindisi|scena e|'
  r'tempo di mezzo|andante|allegro|moderato|largo|maestoso|live|'
  r'remastered|remaster|version|versione)\b',
);
