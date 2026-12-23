import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class PhoneCountry {
  final String name;
  final String dial; // without '+'
  const PhoneCountry(this.name, this.dial);
}

// ponytail: short list of markets we sell in; extend here if a tenant needs more.
const phoneCountries = [
  PhoneCountry('Kenya', '254'),
  PhoneCountry('Uganda', '256'),
  PhoneCountry('Tanzania', '255'),
  PhoneCountry('Rwanda', '250'),
  PhoneCountry('Nigeria', '234'),
  PhoneCountry('South Africa', '27'),
  PhoneCountry('United Kingdom', '44'),
  PhoneCountry('United States', '1'),
];

/// National number → E.164 (`+2547…`), dropping a leading trunk `0`.
/// A number already typed with `+` keeps its own country code.
String toE164(String dial, String national) {
  if (national.trim().startsWith('+')) {
    final full = national.replaceAll(RegExp(r'\D'), '');
    return full.isEmpty ? '' : '+$full';
  }
  final digits = national
      .replaceAll(RegExp(r'\D'), '')
      .replaceFirst(RegExp(r'^0+'), '');
  return digits.isEmpty ? '' : '+$dial$digits';
}

/// Plausible length check (E.164 allows up to 15 digits incl. country code).
bool isPlausiblePhone(String dial, String national) {
  final digits = toE164(dial, national).length - 1; // without '+'
  final code = national.trim().startsWith('+') ? 1 : dial.length;
  return digits - code >= 6 && digits <= 15;
}

/// Phone input: country-code picker + national number, themed by the app.
/// [onChanged] receives the E.164 number ('' while empty) and a validity flag.
class PhoneField extends StatefulWidget {
  final TextEditingController? controller;
  final String? initialValue; // E.164 or national digits
  final InputDecoration decoration; // its prefixIcon is the country picker
  final void Function(String complete, bool isValid) onChanged;

  const PhoneField({
    super.key,
    required this.onChanged,
    this.controller,
    this.initialValue,
    this.decoration = const InputDecoration(hintText: 'e.g. 700 123 456'),
  });

  @override
  State<PhoneField> createState() => _PhoneFieldState();
}

class _PhoneFieldState extends State<PhoneField> {
  late final TextEditingController _ctrl;
  late PhoneCountry _country = phoneCountries.first;
  late final String _stored;

  @override
  void initState() {
    super.initState();
    _ctrl = widget.controller ?? TextEditingController();
    var initial = widget.initialValue?.trim() ?? '';
    if (initial.startsWith('+')) {
      final match = phoneCountries.where(
        (c) => initial.startsWith('+${c.dial}'),
      );
      if (match.isNotEmpty) {
        _country = match.reduce(
          (a, b) => a.dial.length >= b.dial.length ? a : b,
        );
        initial = initial.substring(_country.dial.length + 1);
      }
    }
    if (_ctrl.text.isEmpty) _ctrl.text = initial;
    _stored = toE164(_country.dial, _ctrl.text);
  }

  @override
  void dispose() {
    if (widget.controller == null) _ctrl.dispose();
    super.dispose();
  }

  void _emit() => widget.onChanged(
    toE164(_country.dial, _ctrl.text),
    isPlausiblePhone(_country.dial, _ctrl.text),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TextFormField(
      controller: _ctrl,
      keyboardType: TextInputType.phone,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 +]'))],
      onChanged: (_) => _emit(),
      validator: (text) {
        final number = toE164(_country.dial, text ?? '');
        // One saved before must not stop the rest of the form.
        return number.isEmpty ||
                number == _stored ||
                isPlausiblePhone(_country.dial, text!)
            ? null
            : 'This number is too short or too long';
      },
      decoration: widget.decoration.copyWith(
        prefixIcon: PopupMenuButton<PhoneCountry>(
          tooltip: 'Country code',
          initialValue: _country,
          onSelected: (c) {
            setState(() => _country = c);
            _emit();
          },
          itemBuilder: (_) => [
            for (final c in phoneCountries)
              PopupMenuItem(value: c, child: Text('${c.name}  +${c.dial}')),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '+${_country.dial}',
                  style: TextStyle(color: cs.onSurface),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_drop_down,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
