import 'package:flutter/material.dart';

const ink = Color(0xFF151A16);
const panel = Color(0xFF222923);
const edge = Color(0xFF353E35);
const expeditionOrange = Color(0xFFFF681F);
const cream = Color(0xFFF4EDE1);
const muted = Color(0xFFAFBAAC);

ThemeData trailTheme() => ThemeData(
  brightness: Brightness.dark,
  scaffoldBackgroundColor: ink,
  colorScheme: const ColorScheme.dark(
    primary: expeditionOrange,
    onPrimary: ink,
    surface: panel,
    onSurface: cream,
    secondary: muted,
    outline: edge,
  ),
  fontFamily: 'Manrope',
  appBarTheme: const AppBarTheme(backgroundColor: ink, foregroundColor: cream),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 50),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: ink,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
  ),
  navigationBarTheme: NavigationBarThemeData(
    backgroundColor: panel,
    indicatorColor: expeditionOrange.withValues(alpha: .19),
    iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>((states) {
      return states.contains(WidgetState.selected)
          ? const IconThemeData(color: expeditionOrange)
          : null;
    }),
    labelTextStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
    ),
  ),
);

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => Text(
    title,
    style: const TextStyle(
      fontFamily: 'Oswald',
      fontSize: 30,
      fontWeight: FontWeight.w600,
      color: cream,
      height: 1.15,
    ),
  );
}

class CarPhoto extends StatelessWidget {
  const CarPhoto(this.name, {super.key, this.alignment = Alignment.center});
  final String name;
  final Alignment alignment;
  @override
  Widget build(BuildContext context) => name.isEmpty
      ? const ColoredBox(
          color: panel,
          child: Center(
            child: Icon(Icons.directions_car, size: 56, color: muted),
          ),
        )
      : Image.asset(
          'assets/fleet/$name.jpg',
          fit: BoxFit.cover,
          alignment: alignment,
          errorBuilder: (_, _, _) => const ColoredBox(
            color: panel,
            child: Center(child: Icon(Icons.terrain, color: muted, size: 56)),
          ),
        );
}

void notice(BuildContext context, String value) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
