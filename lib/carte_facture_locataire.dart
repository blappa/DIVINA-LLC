import 'package:flutter/material.dart';

/// Presentation of an invoice row. The caller owns all values and actions.
class CarteFactureLocataire extends StatelessWidget {
  const CarteFactureLocataire({
    super.key,
    required this.icon,
    required this.title,
    required this.payer,
    required this.category,
    required this.metadata,
    required this.balance,
    required this.statusLabel,
    required this.statusColor,
    required this.actions,
    required this.expanded,
    required this.onTap,
  });

  final Widget icon;
  final String title;
  final String payer;
  final String category;
  final String metadata;
  final String balance;
  final String statusLabel;
  final Color statusColor;
  final List<Widget> actions;
  final bool expanded;
  final VoidCallback onTap;

  static const _titleStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: Color(0xFF111827),
  );
  static const _statusStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
  );

  @override
  Widget build(BuildContext context) {
    // Older labels include the payer at the end of the title. Move that text
    // to the payer line without changing the bound label or its contents.
    final suffix = RegExp(
      r'\s*[·•]\s*(pay[eé]e?\s+par\s+.+)$',
      caseSensitive: false,
    ).firstMatch(title);
    final displayedTitle = suffix == null || suffix.start == 0
        ? title
        : title.substring(0, suffix.start);
    final payerText = suffix?.group(1) ?? payer;
    final displayedPayer = payerText.isEmpty
        ? payerText
        : '${payerText[0].toUpperCase()}${payerText.substring(1)}';

    final information = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(displayedTitle, style: _titleStyle, softWrap: true),
        const SizedBox(height: 2),
        Text(
          '$displayedPayer • $category',
          style: const TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
        ),
        const SizedBox(height: 2),
        Text(
          metadata,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
        ),
      ],
    );
    final leading = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: icon,
    );

    double textWidth(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final controlsWidth =
        textWidth(balance, _titleStyle) +
        textWidth(statusLabel, _statusStyle) +
        24 +
        24 +
        actions.length * 40 +
        (actions.length > 1 ? (actions.length - 1) * 12 : 0);
    final minimumInformationWidth = MediaQuery.textScalerOf(context).scale(220);

    final controls = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            balance,
            style: _titleStyle,
            maxLines: 1,
            softWrap: false,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(999),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              statusLabel,
              maxLines: 1,
              softWrap: false,
              style: _statusStyle.copyWith(color: statusColor),
            ),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final action in actions)
              SizedBox(width: 40, height: 40, child: Center(child: action)),
          ],
        ),
      ],
    );

    return SizedBox(
      width: double.infinity,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: expanded ? const Color(0xFFD1D5DB) : const Color(0xFFE5E7EB),
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final horizontal =
                    constraints.maxWidth >= 640 &&
                    constraints.maxWidth - controlsWidth - 40 - 32 >=
                        minimumInformationWidth;
                if (horizontal) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      leading,
                      const SizedBox(width: 16),
                      Expanded(child: information),
                      const SizedBox(width: 16),
                      controls,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        leading,
                        const SizedBox(width: 16),
                        Expanded(child: information),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: controls),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
