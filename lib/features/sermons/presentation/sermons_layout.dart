import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pure layout decision for the Sermons page.
///
/// The 16:9 player is bounded by both the width and the remaining height so
/// short landscape windows never overflow. In split mode the sermon list gets
/// its own scroll viewport; scrolling it never changes the player's height.
@immutable
class SermonsLayoutSpec {
  const SermonsLayoutSpec._({
    required this.useSplit,
    required this.compact,
    required this.showDetails,
    required this.playerColumnWidth,
  });

  final bool useSplit;
  final bool compact;
  final bool showDetails;
  final double playerColumnWidth;

  static const double splitBreakpoint = 760;
  static const double compactSplitBreakpoint = 560;
  static const double playerInset = 28;
  static const double listMinWidth = 300;
  static const double detailsHeightRegular = 96;
  static const double detailsHeightCompact = 76;

  factory SermonsLayoutSpec.resolve({
    required double maxWidth,
    required double maxHeight,
    required Orientation orientation,
  }) {
    final landscape = orientation == Orientation.landscape;
    final useSplit =
        maxWidth >= splitBreakpoint ||
        (landscape && maxWidth >= compactSplitBreakpoint);
    final compact =
        (landscape && maxHeight.isFinite && maxHeight < 520) ||
        (landscape && maxWidth < splitBreakpoint);
    if (!useSplit) {
      return SermonsLayoutSpec._(
        useSplit: false,
        compact: compact,
        showDetails: true,
        playerColumnWidth: maxWidth,
      );
    }

    final height = maxHeight.isFinite ? maxHeight : 600.0;
    final showDetails = height >= 200;
    final detailsBudget = showDetails
        ? (compact ? detailsHeightCompact : detailsHeightRegular)
        : 0.0;
    final heightBound =
        math.max(0.0, height - detailsBudget) * 16 / 9 + playerInset;
    final natural = maxWidth * 6 / 11;
    final listBound = math.max(0.0, maxWidth - listMinWidth);
    final width = math.min(math.min(natural, heightBound), listBound);
    return SermonsLayoutSpec._(
      useSplit: true,
      compact: compact,
      showDetails: showDetails,
      playerColumnWidth: math.max(200.0, width),
    );
  }
}

/// Responsive shell for the Sermons page: bounded 16:9 player plus a list that
/// scrolls independently in split (landscape/tablet) mode.
class SermonsLayout extends StatelessWidget {
  const SermonsLayout({
    required this.player,
    required this.detailsBuilder,
    required this.list,
    super.key,
  });

  final Widget player;
  final Widget Function(BuildContext context, SermonsLayoutSpec spec)
  detailsBuilder;
  final Widget list;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final spec = SermonsLayoutSpec.resolve(
          maxWidth: constraints.maxWidth,
          maxHeight: constraints.maxHeight,
          orientation: MediaQuery.orientationOf(context),
        );
        if (!spec.useSplit) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: _PlayerCard(
                  player: player,
                  details: detailsBuilder(context, spec),
                  bounded: false,
                ),
              ),
              Expanded(child: list),
            ],
          );
        }
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : double.infinity;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: spec.playerColumnWidth,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height),
                  child: _PlayerCard(
                    player: player,
                    details: spec.showDetails
                        ? detailsBuilder(context, spec)
                        : null,
                    bounded: true,
                  ),
                ),
              ),
            ),
            Expanded(child: list),
          ],
        );
      },
    );
  }
}

class _PlayerCard extends StatelessWidget {
  const _PlayerCard({
    required this.player,
    required this.details,
    required this.bounded,
  });

  final Widget player;
  final Widget? details;
  final bool bounded;

  @override
  Widget build(BuildContext context) {
    final detailsWidget = details;
    if (!bounded) {
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [player, ?detailsWidget],
        ),
      );
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        // Loose width + center lets AspectRatio shrink to fit the height
        // budget without breaking the 16:9 ratio.
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(child: player),
          if (detailsWidget != null)
            SizedBox(width: double.infinity, child: detailsWidget),
        ],
      ),
    );
  }
}
