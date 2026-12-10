// word_meaning.dart
//
// Tap a word, see its meaning: the text of a page drawn word by word, every
// word tappable (TappableLine); a tap opens a small panel at the bottom with
// the meaning from the offline dictionary (dictionary.dart).

// tap pehchanna
import 'package:flutter/gestures.dart';
// Flutter widgets
import 'package:flutter/material.dart';

// lughat
import 'dictionary.dart';
// rang aur fonts
import 'theme.dart';

/// Licence notes shown under the meanings of each source.
// har source ka licence note
const _sourceNote = {
  // Quran data
  DictionarySource.quran: 'Quran word-by-word data (Quran_Full_Database_Word_By_Word, Apache-2.0)',
  // Wiktionary Arabic
  DictionarySource.arabic: 'Wiktionary via kaikki.org · CC BY-SA 4.0',
  // Wiktionary Urdu
  DictionarySource.urdu: 'Wiktionary via kaikki.org · CC BY-SA 4.0',
};

/// Opens the meaning panel for [word].
// lafz ka maani panel kholna
Future<void> showWordMeaning(BuildContext context, String word, {OfflineDictionary? dictionary}) {
  // neeche se sheet
  return showModalBottomSheet<void>(
    // context
    context: context,
    // background
    backgroundColor: HarfColors.slate,
    // upar khenchne ka handle
    showDragHandle: true,
    // oonchai content ke hisaab se
    isScrollControlled: true,
    // screen ka zyada se zyada 60%
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
    // panel
    builder: (_) => _MeaningPanel(word: word, dictionary: dictionary),
  );
}

// _MeaningPanel: maani dikhane wala panel
class _MeaningPanel extends StatelessWidget {
  // constructor
  const _MeaningPanel({required this.word, this.dictionary});

  // lafz
  final String word;
  // lughat (pehle se load ho to)
  final OfflineDictionary? dictionary;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // lughat
    final ready = dictionary;
    // load hai to foran maani
    if (ready != null) return _body(context, ready.lookup(word));
    // warna load hone ka intezar
    return FutureBuilder<OfflineDictionary>(
      // lughat load
      future: OfflineDictionary.load(),
      // load ke baad
      builder: (context, snap) {
        // ghalti
        if (snap.hasError) {
          // message
          return const Padding(
            // faasla
            padding: EdgeInsets.all(24),
            // text
            child: Text('The dictionary could not be opened.'),
          );
        }
        // abhi load ho rahi
        if (!snap.hasData) {
          // ghoomta nishaan
          return const Padding(
            // faasla
            padding: EdgeInsets.all(32),
            // beech mein
            child: Center(child: CircularProgressIndicator(color: HarfColors.brightGold)),
          );
        }
        // maani dikhana
        return _body(context, snap.data!.lookup(word));
      },
    );
  }

  // panel ka andar
  Widget _body(BuildContext context, Lookup result) {
    // chhota text style
    final small = Theme.of(context).textTheme.bodySmall;
    // safe area
    return SafeArea(
      // list
      child: ListView(
        // jitni zaroorat
        shrinkWrap: true,
        // faasla
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        // hisse
        children: [
          // tap kiya lafz bara
          Text(result.tapped.isEmpty ? word : result.tapped,
              // beech mein
              textAlign: TextAlign.center,
              // right to left
              textDirection: TextDirection.rtl,
              // font
              style: scriptStyle('arabic', size: 28, color: HarfColors.brightGold)),
          // doosri shakal mein mila ho to
          if (result.foundAs != null)
            // found as
            Text('found as: ${result.foundAs}',
                textAlign: TextAlign.center, textDirection: TextDirection.rtl, style: small),
          // lakeer
          const Divider(color: HarfColors.gold),
          // nahi mila
          if (!result.found)
            // message
            const Padding(
              // faasla
              padding: EdgeInsets.symmetric(vertical: 16),
              // text
              child: Text('Maani nahi mila', textAlign: TextAlign.center, style: TextStyle(fontSize: 16)),
            )
          // warna
          else
            // pehli 4 entries
            for (final e in result.entries.take(4)) ...[
              // faasla
              const SizedBox(height: 6),
              // row
              Row(
                // hisse
                children: [
                  // baaki jagah
                  Expanded(
                    // source ka naam
                    child: Text(e.source.label,
                        style: const TextStyle(color: HarfColors.gold, fontWeight: FontWeight.w600)),
                  ),
                  // lafz
                  Text(e.word, textDirection: TextDirection.rtl, style: scriptStyle('arabic', size: 18)),
                ],
              ),
              // pehle 5 maani
              for (final m in e.meanings.take(5))
                // padding
                Padding(
                  // faasla
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  // maani
                  child: Text('•  $m'),
                ),
            ],
          // mila ho to
          if (result.found) ...[
            // faasla
            const SizedBox(height: 14),
            // har source ek dafa
            for (final s in {for (final e in result.entries.take(4)) e.source})
              // licence note
              Text(_sourceNote[s]!, style: small?.copyWith(fontSize: 10, color: Colors.white54)),
          ],
        ],
      ),
    );
  }
}

/// One line of text, right to left, in which every word can be tapped for
/// its meaning. [highlight]: ranges of the line shown with a gold background.
// TappableLine: line jis ka har lafz tap ho sakta hai
class TappableLine extends StatefulWidget {
  // constructor
  const TappableLine(this.line,
      {super.key, required this.style, this.highlight = const [], this.highlightColor, this.onWord});

  // line
  final String line;
  // style
  final TextStyle style;
  // highlight ki ranges
  final List<(int, int)> highlight;
  // highlight ka rang
  final Color? highlightColor;

  /// Called with the tapped word (default: the meaning panel opens).
  // tap par kya ho (default: maani panel)
  final ValueChanged<String>? onWord;

  // state
  @override
  // state banana
  State<TappableLine> createState() => _TappableLineState();
}

// line ki state
class _TappableLineState extends State<TappableLine> {
  // har lafz ka tap recognizer
  final _taps = <TapGestureRecognizer>[];

  // band karte waqt
  @override
  // dispose
  void dispose() {
    // har recognizer
    for (final t in _taps) {
      // khatam
      t.dispose();
    }
    // parent
    super.dispose();
  }

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // purane recognizers
    for (final t in _taps) {
      // khatam
      t.dispose();
    }
    // list khaali
    _taps.clear();
    // text ke hisse
    final spans = <InlineSpan>[];
    // line
    final line = widget.line;
    // lafz aur spaces alag alag
    for (final m in RegExp(r'\S+|\s+').allMatches(line)) {
      // hissa
      final text = m[0]!;
      // space hai
      if (text.trim().isEmpty) {
        // saada text
        spans.add(TextSpan(text: text));
        // agla
        continue;
      }
      // highlight range mein hai?
      final marked = widget.highlight.any((r) => r.$1 < m.end && r.$2 > m.start);
      // tap recognizer
      final tap = TapGestureRecognizer()
        // tap par onWord ya maani panel
        ..onTap = () => widget.onWord != null ? widget.onWord!(text) : showWordMeaning(context, text);
      // list mein (baad mein dispose)
      _taps.add(tap);
      // lafz jorna
      spans.add(TextSpan(
        // text
        text: text,
        // tap
        recognizer: tap,
        // highlight ho to
        style: marked
            // rangeen background
            ? TextStyle(backgroundColor: widget.highlightColor ?? HarfColors.highlight, color: HarfColors.text)
            // warna saada
            : null,
      ));
    }
    // poori line right to left
    return Text.rich(TextSpan(style: widget.style, children: spans),
        textDirection: TextDirection.rtl, textAlign: TextAlign.right);
  }
}
