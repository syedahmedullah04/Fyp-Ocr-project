// theme.dart
//
// HarfScan look: black and charcoal surfaces with a restrained pastel-green
// accent (buttons, selected items, progress, highlights). Urdu text is set in
// Nastaliq, Arabic in Naskh, the interface in Inter.

// Flutter widgets
import 'package:flutter/material.dart';
// Google fonts
import 'package:google_fonts/google_fonts.dart';

/// False in widget tests, where fonts cannot be downloaded: the default
/// font is used instead of Google Fonts.
// Google fonts on/off (tests mein off)
bool harfUseGoogleFonts = true;

/// [GoogleFonts] style, or a plain [TextStyle] when [harfUseGoogleFonts] is off.
// font ka style banana
TextStyle harfFont(TextStyle Function({double? fontSize, FontWeight? fontWeight, Color? color,
            double? height, double? letterSpacing})
        font,
    {double? fontSize, FontWeight? fontWeight, Color? color, double? height, double? letterSpacing}) {
  // saada style
  final style = TextStyle(
      fontSize: fontSize, fontWeight: fontWeight, color: color, height: height, letterSpacing: letterSpacing);
  // fonts off ho to saada
  if (!harfUseGoogleFonts) return style;
  // warna Google font
  return font(
      fontSize: fontSize, fontWeight: fontWeight, color: color, height: height, letterSpacing: letterSpacing);
}

// HarfColors: app ke saare rang
class HarfColors {
  // object nahi banta
  const HarfColors._();

  // ---- Design system ------------------------------------------------------
  // sab se gehra background
  static const Color background = Color(0xFF0B0D0C); // deep near-black
  // doosra background
  static const Color charcoal = Color(0xFF111512); // secondary background
  // cards ka rang
  static const Color surface = Color(0xFF181E19); // cards, sheets, dialogs
  // hara accent
  static const Color green = Color(0xFFB7E4C7); // primary pastel green
  // gehra hara
  static const Color greenDeep = Color(0xFF95D5B2); // interactive states
  // text
  static const Color text = Color(0xFFF1F5F1); // headings, main text
  // halka text
  static const Color textMuted = Color(0xFFA4AEA6); // descriptions
  // border
  static const Color border = Color(0xFF2A342D); // borders, dividers
  // band cheezon ka rang
  static const Color disabled = Color(0xFF626B64);
  // error
  static const Color error = Color(0xFFEF8F8F); // readable on dark surfaces
  // hare par text
  static const Color onGreen = Color(0xFF0B0D0C); // text / icons on green

  // ---- Names used throughout the app (kept so every screen follows the
  // new palette): navy = page background, slate = surface, gold = accent,
  // brightGold = strong accent, ink = text.
  // purane naam naye rangon par
  static const Color navy = background;
  // surface
  static const Color slate = surface;
  // accent
  static const Color gold = greenDeep;
  // tez accent
  static const Color brightGold = green;
  // text
  static const Color ink = text;

  /// Subtle top-to-bottom page gradient (near-black to charcoal).
  // upar se neeche gradient
  static const LinearGradient backgroundGradient = LinearGradient(
    // upar se
    begin: Alignment.topCenter,
    // neeche tak
    end: Alignment.bottomCenter,
    // rang
    colors: [background, charcoal],
  );

  /// Accent fill for small emphasised elements (no shine).
  // accent fill
  static const LinearGradient goldSheen = LinearGradient(colors: [green, green]);

  /// Background behind words read with low confidence (review hint).
  // kam confidence lafz ka background
  static const Color lowConfidence = Color(0x66EF8F8F);

  /// Background behind a found / selected word.
  // mile/chune lafz ka background
  static const Color highlight = Color(0x8095D5B2);
}

// app ka poora theme banana
ThemeData buildHarfTheme() {
  // buniyadi theme
  final base = ThemeData(
    // Material 3
    useMaterial3: true,
    // dark
    brightness: Brightness.dark,
    // rang scheme
    colorScheme: const ColorScheme.dark(
      // primary
      primary: HarfColors.green,
      // primary par text
      onPrimary: HarfColors.onGreen,
      // secondary
      secondary: HarfColors.greenDeep,
      // secondary par text
      onSecondary: HarfColors.onGreen,
      // surface
      surface: HarfColors.surface,
      // surface par text
      onSurface: HarfColors.text,
      // upar wala surface
      surfaceContainerHighest: HarfColors.charcoal,
      // outline
      outline: HarfColors.border,
      // halka outline
      outlineVariant: HarfColors.border,
      // error
      error: HarfColors.error,
      // error par text
      onError: HarfColors.onGreen,
    ),
    // screen ka background
    scaffoldBackgroundColor: HarfColors.background,
    // lakeer ka rang
    dividerColor: HarfColors.border,
  );
  // Inter font aur text rang
  final text = (harfUseGoogleFonts ? GoogleFonts.interTextTheme(base.textTheme) : base.textTheme)
      .apply(bodyColor: HarfColors.text, displayColor: HarfColors.text);
  // buttons ki shakal
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  // theme mein tabdeeliyan
  return base.copyWith(
    // text
    textTheme: text.copyWith(
      // chhota text halka
      bodySmall: text.bodySmall?.copyWith(color: HarfColors.textMuted),
    ),
    // upar ki patti
    appBarTheme: AppBarTheme(
      // background
      backgroundColor: HarfColors.background,
      // tint nahi
      surfaceTintColor: Colors.transparent,
      // saaya nahi
      elevation: 0,
      // scroll par bhi nahi
      scrolledUnderElevation: 0,
      // text/icon rang
      foregroundColor: HarfColors.text,
      // icon rang
      iconTheme: const IconThemeData(color: HarfColors.text),
      // title font
      titleTextStyle: harfFont(GoogleFonts.inter,
          fontSize: 18, fontWeight: FontWeight.w600, color: HarfColors.text, letterSpacing: 0.1),
    ),
    // cards
    cardTheme: CardThemeData(
      // rang
      color: HarfColors.surface,
      // tint nahi
      surfaceTintColor: Colors.transparent,
      // saaya nahi
      elevation: 0,
      // margin nahi
      margin: EdgeInsets.zero,
      // shakal
      shape: RoundedRectangleBorder(
        // gol kone
        borderRadius: BorderRadius.circular(14),
        // border
        side: const BorderSide(color: HarfColors.border),
      ),
    ),
    // dialogs
    dialogTheme: DialogThemeData(
      // rang
      backgroundColor: HarfColors.surface,
      // tint nahi
      surfaceTintColor: Colors.transparent,
      // shakal
      shape: RoundedRectangleBorder(
        // gol kone
        borderRadius: BorderRadius.circular(16),
        // border
        side: const BorderSide(color: HarfColors.border),
      ),
    ),
    // neeche ki sheet
    bottomSheetTheme: const BottomSheetThemeData(
      // rang
      backgroundColor: HarfColors.surface,
      // tint nahi
      surfaceTintColor: Colors.transparent,
      // handle dikhao
      showDragHandle: true,
      // handle ka rang
      dragHandleColor: HarfColors.disabled,
    ),
    // drawer
    drawerTheme: const DrawerThemeData(
      // rang
      backgroundColor: HarfColors.charcoal,
      // tint nahi
      surfaceTintColor: Colors.transparent,
      // seedhe kone
      shape: RoundedRectangleBorder(),
    ),
    // popup menu
    popupMenuTheme: PopupMenuThemeData(
      // rang
      color: HarfColors.surface,
      // tint nahi
      surfaceTintColor: Colors.transparent,
      // shakal
      shape: RoundedRectangleBorder(
        // gol kone
        borderRadius: BorderRadius.circular(12),
        // border
        side: const BorderSide(color: HarfColors.border),
      ),
    ),
    // bhare buttons
    filledButtonTheme: FilledButtonThemeData(
      // style
      style: FilledButton.styleFrom(
        // hara
        backgroundColor: HarfColors.green,
        // text rang
        foregroundColor: HarfColors.onGreen,
        // band ka rang
        disabledBackgroundColor: HarfColors.border,
        // band text
        disabledForegroundColor: HarfColors.disabled,
        // font
        textStyle: harfFont(GoogleFonts.inter, fontWeight: FontWeight.w600, fontSize: 15),
        // shakal
        shape: shape,
      ),
    ),
    // outline buttons
    outlinedButtonTheme: OutlinedButtonThemeData(
      // style
      style: OutlinedButton.styleFrom(
        // text rang
        foregroundColor: HarfColors.text,
        // border
        side: const BorderSide(color: HarfColors.border),
        // shakal
        shape: shape,
      ),
    ),
    // text buttons
    textButtonTheme: TextButtonThemeData(
      // rang
      style: TextButton.styleFrom(foregroundColor: HarfColors.greenDeep),
    ),
    // icon buttons
    iconButtonTheme: IconButtonThemeData(
      // rang
      style: IconButton.styleFrom(foregroundColor: HarfColors.text),
    ),
    // floating button
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      // hara
      backgroundColor: HarfColors.green,
      // icon rang
      foregroundColor: HarfColors.onGreen,
      // halka saaya
      elevation: 2,
    ),
    // text boxes
    inputDecorationTheme: InputDecorationTheme(
      // bhara hua
      filled: true,
      // rang
      fillColor: HarfColors.charcoal,
      // label
      labelStyle: const TextStyle(color: HarfColors.textMuted),
      // hint
      hintStyle: const TextStyle(color: HarfColors.disabled),
      // border
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: HarfColors.border)),
      // aam border
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: HarfColors.border)),
      // focus border
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: HarfColors.greenDeep, width: 1.4)),
    ),
    // switch
    switchTheme: SwitchThemeData(
      // gol hissa
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? HarfColors.onGreen : HarfColors.textMuted),
      // track
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? HarfColors.green : HarfColors.border),
    ),
    // slider
    sliderTheme: const SliderThemeData(
      // bhara track
      activeTrackColor: HarfColors.green,
      // khaali track
      inactiveTrackColor: HarfColors.border,
      // gol hissa
      thumbColor: HarfColors.green,
    ),
    // progress
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      // rang
      color: HarfColors.green,
      // track
      linearTrackColor: HarfColors.border,
    ),
    // list rows ke icons
    listTileTheme: const ListTileThemeData(iconColor: HarfColors.textMuted),
    // snackbar
    snackBarTheme: const SnackBarThemeData(
      // rang
      backgroundColor: HarfColors.surface,
      // text
      contentTextStyle: TextStyle(color: HarfColors.text),
      // tairta hua
      behavior: SnackBarBehavior.floating,
    ),
    // tooltip
    tooltipTheme: const TooltipThemeData(
      // shakal
      decoration: BoxDecoration(color: HarfColors.surface, borderRadius: BorderRadius.all(Radius.circular(8))),
      // text
      textStyle: TextStyle(color: HarfColors.text, fontSize: 12),
    ),
  );
}

/// Reading font for recognised text: Nastaliq for Urdu (as printed in the
/// books), Naskh for Arabic.
// parhne ka font: Arabic Naskh, Urdu Nastaliq
TextStyle scriptStyle(String language, {double size = 20, Color? color}) {
  // rang
  final c = color ?? HarfColors.text;
  // Arabic ya Urdu
  return language == 'arabic'
      ? harfFont(GoogleFonts.notoNaskhArabic, fontSize: size, height: 1.8, color: c)
      : harfFont(GoogleFonts.notoNastaliqUrdu, fontSize: size * 0.9, height: 2.2, color: c);
}

/// HarfScan mark: the letter ح in a rounded pastel-green tile, with the
/// wordmark next to or under it.
// HarfLogo: app ka logo
class HarfLogo extends StatelessWidget {
  // constructor
  const HarfLogo({super.key, this.size = 92, this.showTagline = true, this.showName = true, this.row = false});

  // size
  final double size;
  // tagline?
  final bool showTagline;
  // naam?
  final bool showName;

  /// Mark and wordmark side by side (compact headers) instead of stacked.
  // ek line mein?
  final bool row;

  // UI
  @override
  // build
  Widget build(BuildContext context) {
    // hara dabba
    final mark = Container(
      // chaudai
      width: size,
      // oonchai
      height: size,
      // shakal
      decoration: BoxDecoration(
        // hara
        color: HarfColors.green,
        // gol kone
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      // beech mein
      alignment: Alignment.center,
      // ح harf
      child: Text('ح',
          // font
          style: harfFont(GoogleFonts.notoNaskhArabic,
              fontSize: size * 0.52, fontWeight: FontWeight.w700, color: HarfColors.onGreen, height: 1.25)),
    );
    // HarfScan naam
    final name = Text('HarfScan',
        // font
        style: harfFont(GoogleFonts.inter,
            // size
            fontSize: row ? size * 0.62 : size * 0.34,
            // bold
            fontWeight: FontWeight.w700,
            // rang
            color: HarfColors.text,
            letterSpacing: -0.2));
    // ek line
    if (row) {
      // row
      return Row(mainAxisSize: MainAxisSize.min, children: [
        // logo
        mark,
        // naam
        if (showName) ...[SizedBox(width: size * 0.35), name],
      ]);
    }
    // upar neeche
    return Column(
      // jitni zaroorat
      mainAxisSize: MainAxisSize.min,
      // hisse
      children: [
        // logo
        mark,
        // naam
        if (showName) ...[SizedBox(height: size * 0.16), name],
        // tagline
        if (showTagline) ...[
          // faasla
          const SizedBox(height: 4),
          // tagline text
          Text('Urdu & Arabic OCR for historical books',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: HarfColors.textMuted)),
        ],
      ],
    );
  }
}

/// Small section caption ("CONTINUE READING").
// SectionLabel: chhoti heading
class SectionLabel extends StatelessWidget {
  // constructor
  const SectionLabel(this.text, {super.key});

  // text
  final String text;

  // UI
  @override
  // build
  Widget build(BuildContext context) => Padding(
        // faasla
        padding: const EdgeInsets.only(left: 2, bottom: 10),
        // bare huroof mein
        child: Text(text.toUpperCase(),
            style: const TextStyle(
                color: HarfColors.textMuted, fontSize: 11.5, letterSpacing: 1.3, fontWeight: FontWeight.w600)),
      );
}

/// Background used by every screen (near-black, flat).
// HarfBackground: har screen ka background
class HarfBackground extends StatelessWidget {
  // constructor
  const HarfBackground({super.key, required this.child});

  // andar ka widget
  final Widget child;

  // UI
  @override
  // rangeen dabba
  Widget build(BuildContext context) => ColoredBox(color: HarfColors.background, child: child);
}
