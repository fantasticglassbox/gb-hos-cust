import 'package:flutter/material.dart';
import 'package:gb_hos_cust/services/localization_service.dart';
import 'package:gb_hos_cust/utils/display_size_helper.dart';

/// Compact "how to order" popup.
///
/// Guests told the front desk they couldn't work out how to place an order, so
/// this is shown once per stay on the way into a menu — before the food, while
/// the guest is still asking "what do I do here?" — and is reachable any time
/// afterwards from the "?" button in the menu's top bar.
///
/// Keep it short. It is three instructions and a dismiss button; anything else
/// pushes it toward the size of a page, and a page is what guests skip.
///
/// Wording rules for anything edited here: one instruction per step, name each
/// button exactly as it appears on screen, no app jargon ("basket", "checkout",
/// "browse"), and no sentence that isn't part of placing the order.
class HowToOrderGuide extends StatelessWidget {
  const HowToOrderGuide({super.key});

  static const Color _accent = Color(0xFF06A77D);
  static const Color _ink = Color(0xFF1A1A2E);

  /// Present the guide. Awaiting this resolves when the guest dismisses it.
  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const HowToOrderGuide(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = LocalizationService();
    // Text honours the hotel's display_size setting. A hotel that turned on
    // large text did so for guests who need it, and those are the same guests
    // most likely to be reading these steps.
    final ds = DisplaySizeHelper();

    return Container(
      // Never taller than it needs to be, but if a hotel's translation runs
      // long (or large text is on) the steps scroll rather than overflow.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 10, bottom: 14),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.restaurant_menu_rounded,
                            color: _accent, size: ds.scaleIconSize(22)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            l10n.translate('how_to_order_title',
                                fallback: 'How to order'),
                            style: TextStyle(
                              fontSize: ds.scaleFontSize(20),
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: ds.scaleSpacing(18)),
                    _StepRow(
                      step: '1',
                      text: l10n.translate('how_to_order_step1',
                          fallback: 'Tap the food you want.'),
                    ),
                    // Steps 2 and 3 quote the buttons by name, and the names
                    // come from the same keys the buttons themselves render
                    // with. A hotel that retranslates "Add to Cart" can't
                    // leave these steps pointing at a button that no longer
                    // reads that way. Buttons are named rather than described
                    // by colour or position for the same reason — the bottom
                    // bar is dark navy with a green button on it, so "the
                    // green bar" would send a guest looking for the wrong
                    // thing.
                    _StepRow(
                      step: '2',
                      text: l10n.translate(
                        'how_to_order_step2',
                        fallback: 'Tap the green "{\$button}" button.',
                        params: {
                          'button': l10n.translate('add_to_cart',
                              fallback: 'Add to Cart')
                        },
                      ),
                    ),
                    _StepRow(
                      step: '3',
                      text: l10n.translate(
                        'how_to_order_step3',
                        fallback:
                            'Tap "{\$placeOrder}" at the bottom, then "{\$confirm}".',
                        params: {
                          'placeOrder': l10n.translate('place_order',
                              fallback: 'Place Order'),
                          'confirm': l10n.translate('confirm_order',
                              fallback: 'Confirm order'),
                        },
                      ),
                      isLast: true,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: _accent,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    l10n.translate('got_it', fallback: 'Got it'),
                    style: TextStyle(
                      fontSize: ds.scaleFontSize(16),
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One numbered step: green badge, one line of instruction, nothing else.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.step,
    required this.text,
    this.isLast = false,
  });

  final String step;
  final String text;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final ds = DisplaySizeHelper();
    // The badge grows with the digit inside it, otherwise a 1.8x number
    // overflows a fixed circle at the extra_large setting.
    final badge = ds.scaleFontSize(28);

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : ds.scaleSpacing(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: badge,
            height: badge,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: HowToOrderGuide._accent,
              shape: BoxShape.circle,
            ),
            child: Text(
              step,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: ds.scaleFontSize(15),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: ds.scaleFontSize(16),
                  fontWeight: FontWeight.w600,
                  color: HowToOrderGuide._ink,
                  height: 1.35,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
