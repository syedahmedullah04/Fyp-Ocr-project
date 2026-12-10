// harf_navigation.dart
//
// App navigation. Phones: a left drawer opened from the hamburger in the
// header. Wide screens with a pointer (tablet / desktop): a narrow rail of
// icons that expands on hover to show the logo and the labels, and can be
// pinned open.

// Flutter widgets
import 'package:flutter/material.dart';

// rang aur logo
import 'theme.dart';

// HarfDestination: menu ki jagahein
enum HarfDestination {
  // Home
  home('Home', Icons.home_outlined, Icons.home_rounded),
  // My Library
  library('My Library', Icons.collections_bookmark_outlined, Icons.collections_bookmark),
  // Scan History
  history('Scan History', Icons.history_rounded, Icons.history_rounded),
  // Favorites
  favorites('Favorites', Icons.star_outline_rounded, Icons.star_rounded),
  // E-books
  ebooks('E-books', Icons.auto_stories_outlined, Icons.auto_stories),
  // Settings
  settings('Settings', Icons.settings_outlined, Icons.settings),
  // Help
  help('Help & Feedback', Icons.help_outline_rounded, Icons.help_rounded);

  // naam aur do icons
  const HarfDestination(this.label, this.icon, this.selectedIcon);
  // naam
  final String label;
  // aam icon
  final IconData icon;
  // chuna hua icon
  final IconData selectedIcon;

  /// Settings and Help come after a divider.
  // Settings aur Help lakeer ke baad
  bool get secondary => this == settings || this == help;
}

/// Width from which the hover rail replaces the drawer.
// is chaudai se bari screen par side rail
const wideLayoutWidth = 840.0;

// bari screen hai?
bool isWideLayout(BuildContext context) => MediaQuery.sizeOf(context).width >= wideLayoutWidth;

/// One row of the drawer / expanded rail.
// _NavItem: menu ki ek row
class _NavItem extends StatelessWidget {
  // constructor
  const _NavItem({required this.destination, required this.selected, required this.onTap, this.expanded = true});

  // kahan jaana
  final HarfDestination destination;
  // chuna hua?
  final bool selected;
  // tap
  final VoidCallback onTap;
  // khula (naam ke saath) ya sirf icon
  final bool expanded;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // chuna ho to hara, warna halka
    final color = selected ? HarfColors.green : HarfColors.textMuted;
    // row ka dabba
    final row = Container(
      // oonchai
      height: 46,
      // faasla
      padding: EdgeInsets.symmetric(horizontal: expanded ? 14 : 0),
      // shakal
      decoration: BoxDecoration(
        // chuna ho to halka hara background
        color: selected ? HarfColors.green.withValues(alpha: 0.10) : Colors.transparent,
        // gol kone
        borderRadius: BorderRadius.circular(10),
      ),
      // row
      child: Row(
        // khula ho to bayein, warna beech
        mainAxisAlignment: expanded ? MainAxisAlignment.start : MainAxisAlignment.center,
        // hisse
        children: [
          // icon
          Icon(selected ? destination.selectedIcon : destination.icon, size: 22, color: color),
          // khula ho to naam bhi
          if (expanded) ...[
            // faasla
            const SizedBox(width: 14),
            // jagah ke hisaab se
            Flexible(
              // naam
              child: Text(destination.label,
                  // ek line
                  maxLines: 1,
                  // lamba ho to fade
                  overflow: TextOverflow.fade,
                  // line na toote
                  softWrap: false,
                  // style
                  style: TextStyle(
                      color: selected ? HarfColors.text : HarfColors.textMuted,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      fontSize: 14.5)),
            ),
          ],
        ],
      ),
    );
    // tap ho sakne wala
    final item = Material(
      // transparent
      color: Colors.transparent,
      // tap
      child: InkWell(
        // tap
        onTap: onTap,
        // gol kone
        borderRadius: BorderRadius.circular(10),
        // tap ka rang
        splashColor: HarfColors.green.withValues(alpha: 0.12),
        // row
        child: row,
      ),
    );
    // padding
    return Padding(
      // upar neeche faasla
      padding: const EdgeInsets.symmetric(vertical: 2),
      // band rail mein tooltip
      child: expanded ? item : Tooltip(message: destination.label, preferBelow: false, child: item),
    );
  }
}

// menu ki saari rows
List<Widget> _items(HarfDestination current, ValueChanged<HarfDestination> onSelect, {bool expanded = true}) => [
      // pehle aam jagahein
      for (final d in HarfDestination.values.where((d) => !d.secondary))
        // row
        _NavItem(destination: d, selected: d == current, onTap: () => onSelect(d), expanded: expanded),
      // lakeer
      const Padding(
        // faasla
        padding: EdgeInsets.symmetric(vertical: 10),
        // lakeer
        child: Divider(height: 1, color: HarfColors.border),
      ),
      // phir Settings aur Help
      for (final d in HarfDestination.values.where((d) => d.secondary))
        // row
        _NavItem(destination: d, selected: d == current, onTap: () => onSelect(d), expanded: expanded),
    ];

/// Phone navigation: closes itself, then reports the chosen destination.
// HarfDrawer: phone ka bayein menu
class HarfDrawer extends StatelessWidget {
  // constructor
  const HarfDrawer({super.key, required this.current, required this.onSelect});

  // abhi ki screen
  final HarfDestination current;
  // chunne par
  final ValueChanged<HarfDestination> onSelect;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // drawer
    return Drawer(
      // chaudai
      width: 286,
      // safe area
      child: SafeArea(
        // padding
        child: Padding(
          // faasla
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 14),
          // column
          child: Column(
            // poori chaudai
            crossAxisAlignment: CrossAxisAlignment.stretch,
            // hisse
            children: [
              // logo
              const Padding(
                // faasla
                padding: EdgeInsets.fromLTRB(6, 0, 0, 22),
                // logo
                child: Align(alignment: Alignment.centerLeft, child: HarfLogo(size: 34, row: true, showTagline: false)),
              ),
              // menu rows
              ..._items(current, (d) {
                // pehle drawer band
                Navigator.of(context).pop(); // close the drawer first
                // nayi jagah ho to batana
                if (d != current) onSelect(d);
              }),
              // beech mein jagah
              const Spacer(),
              // neeche ki line
              const Padding(
                // faasla
                padding: EdgeInsets.only(left: 6),
                // text
                child: Text('Urdu & Arabic book digitizer',
                    style: TextStyle(color: HarfColors.disabled, fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wide-screen navigation: 72 px of icons, expanding to 240 px on hover
/// (or when pinned).
// HarfNavRail: bari screen ka side menu
class HarfNavRail extends StatefulWidget {
  // constructor
  const HarfNavRail({super.key, required this.current, required this.onSelect});

  // abhi ki screen
  final HarfDestination current;
  // chunne par
  final ValueChanged<HarfDestination> onSelect;

  // state
  @override
  // state banana
  State<HarfNavRail> createState() => _HarfNavRailState();
}

// rail ki state
class _HarfNavRailState extends State<HarfNavRail> {
  // mouse upar hai?
  bool _hover = false;
  // pin kiya?
  bool _pinned = false;

  // khula hai?
  bool get _open => _hover || _pinned;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // mouse ko sunna
    return MouseRegion(
      // mouse aaya = khol do
      onEnter: (_) => setState(() => _hover = true),
      // mouse gaya = band
      onExit: (_) => setState(() => _hover = false),
      // chaudai animation ke saath
      child: AnimatedContainer(
        // 200 ms
        duration: const Duration(milliseconds: 200),
        // animation curve
        curve: Curves.easeOutCubic,
        // khula 240, band 72
        width: _open ? 240 : 72,
        // shakal
        decoration: const BoxDecoration(
          // rang
          color: HarfColors.charcoal,
          // daayein border
          border: Border(right: BorderSide(color: HarfColors.border)),
        ),
        // bahar ka hissa kaatna
        child: ClipRect(
          // andar ka content
          child: OverflowBox(
            // bayein upar
            alignment: Alignment.topLeft,
            // kam se kam
            minWidth: 72,
            // zyada se zyada
            maxWidth: _open ? 240 : 72,
            // safe area
            child: SafeArea(
              // daayein nahi
              right: false,
              // padding
              child: Padding(
                // faasla
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
                // column
                child: Column(
                  // poori chaudai
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  // hisse
                  children: [
                    // logo ki row
                    SizedBox(
                      // oonchai
                      height: 40,
                      // row
                      child: Row(
                        // hisse
                        children: [
                          // baaki jagah
                          Expanded(
                            // align
                            child: Align(
                              // khula ho to bayein
                              alignment: _open ? Alignment.centerLeft : Alignment.center,
                              // logo (khula ho to naam bhi)
                              child: HarfLogo(size: 32, row: true, showTagline: false, showName: _open),
                            ),
                          ),
                          // khula ho to pin button
                          if (_open)
                            // button
                            IconButton(
                              // tooltip
                              tooltip: _pinned ? 'Unpin menu' : 'Keep menu open',
                              // size
                              iconSize: 18,
                              // pin ho to hara
                              color: _pinned ? HarfColors.green : HarfColors.textMuted,
                              // icon
                              icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
                              // pin on/off
                              onPressed: () => setState(() => _pinned = !_pinned),
                            ),
                        ],
                      ),
                    ),
                    // faasla
                    const SizedBox(height: 20),
                    // menu rows
                    ..._items(widget.current, widget.onSelect, expanded: _open),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
