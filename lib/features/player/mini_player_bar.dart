import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:subsonic_api/subsonic_api.dart';

import '../../audio/audio_player_service.dart';
import '../../core/providers.dart';
import '../../l10n/l10n.dart';
import '../shared/media_widgets.dart';
import 'queue_panel.dart';
import 'sleep_timer_sheet.dart';

typedef _MiniPlayerState = ({
  PlayableItem? item,
  Duration? duration,
  bool playing,
  AppLoopMode loopMode,
  bool shuffle,
  double volume,
});

/// Progress bar that only follows the audio service's throttled snapshots.
///
/// The mini player stays visible on static pages such as `/artists`, so it must
/// not interpolate the position with a per-frame ticker: it rebuilds only when
/// a new snapshot arrives and renders that snapshot's position against its
/// duration.
class _PlaybackProgressBar extends StatefulWidget {
  const _PlaybackProgressBar({required this.service, required this.duration});

  final AudioPlayerService service;
  final Duration? duration;

  @override
  State<_PlaybackProgressBar> createState() => _PlaybackProgressBarState();
}

class _PlaybackProgressBarState extends State<_PlaybackProgressBar> {
  StreamSubscription<PlayerSnapshot>? _subscription;
  PlayerSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.service.currentSnapshot;
    _subscribe(widget.service);
  }

  @override
  void didUpdateWidget(covariant _PlaybackProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      unawaited(_subscription?.cancel());
      _snapshot = widget.service.currentSnapshot;
      _subscribe(widget.service);
    }
  }

  void _subscribe(AudioPlayerService service) {
    _subscription = service.snapshot.listen(_onSnapshot);
  }

  void _onSnapshot(PlayerSnapshot snapshot) {
    if (!mounted) {
      return;
    }
    final previous = _snapshot;
    if (previous != null &&
        previous.position == snapshot.position &&
        previous.duration == snapshot.duration) {
      _snapshot = snapshot;
      return;
    }
    setState(() => _snapshot = snapshot);
  }

  Duration? get _effectiveDuration {
    final snapshotDuration = _snapshot?.duration;
    if (snapshotDuration != null && snapshotDuration > Duration.zero) {
      return snapshotDuration;
    }
    final fallback = widget.duration;
    if (fallback != null && fallback > Duration.zero) {
      return fallback;
    }
    return null;
  }

  double get _progress {
    final duration = _effectiveDuration;
    if (duration == null) {
      // Sources without a usable duration (internet radio, missing metadata)
      // get a deterministic empty track: an indeterminate value would make
      // LinearProgressIndicator repeat its internal animation controller and
      // keep scheduling frames on static pages.
      return 0.0;
    }
    final rawPosition = _snapshot?.position ?? Duration.zero;
    final position = rawPosition < Duration.zero
        ? Duration.zero
        : (rawPosition > duration ? duration : rawPosition);
    return (position.inMilliseconds / duration.inMilliseconds)
        .clamp(0, 1)
        .toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: _progress,
      minHeight: 2.5,
      backgroundColor: const Color(0xFF242632),
      valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF1E7BF6)),
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({required this.service, super.key});

  final AudioPlayerService service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 600;
    final isMedium = screenWidth >= 780;
    final isDesktop = screenWidth >= 980;
    final current = service.currentSnapshot;

    return StreamBuilder<_MiniPlayerState>(
      stream: service.snapshot
          .map(
            (state) => (
              item: state.currentItem,
              duration: state.duration,
              playing: state.playing,
              loopMode: state.loopMode,
              shuffle: state.shuffle,
              volume: state.volume,
            ),
          )
          .distinct(),
      initialData: (
        item: current?.currentItem,
        duration: current?.duration,
        playing: current?.playing ?? false,
        loopMode: current?.loopMode ?? AppLoopMode.off,
        shuffle: current?.shuffle ?? false,
        volume: current?.volume ?? 1.0,
      ),
      builder: (context, snapshot) {
        final state =
            snapshot.data ??
            (
              item: null,
              duration: null,
              playing: false,
              loopMode: AppLoopMode.off,
              shuffle: false,
              volume: 1.0,
            );
        final item = state.item;
        if (item == null) {
          return const SizedBox.shrink();
        }
        final duration = state.duration ?? item.duration;
        final starredIds = ref.watch(starredIdsProvider);
        final isStarred = starredIds.songs.contains(item.id);

        return Padding(
          padding: EdgeInsets.fromLTRB(
            isCompact ? 8 : 14,
            0,
            isCompact ? 8 : 14,
            isCompact ? 4 : 10,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF181A22),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF282A36), width: 1.0),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: isCompact
                ? InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => context.push('/player'),
                    child: _buildCompactContent(
                      context: context,
                      service: service,
                      item: item,
                      duration: duration,
                      playing: state.playing,
                    ),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // Top Progress Indicator
                      _PlaybackProgressBar(
                        service: service,
                        duration: duration,
                      ),

                      // Player Controls Bar
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          children: <Widget>[
                            // Left Section: Artwork & Track Info
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: isCompact ? 130 : 190,
                                minWidth: 100,
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => context.push('/player'),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      SizedBox.square(
                                        dimension: 40,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: item.artworkUrl == null
                                              ? Container(
                                                  color: const Color(
                                                    0xFF22242D,
                                                  ),
                                                  child: const Icon(
                                                    Icons.music_note_rounded,
                                                    color: Color(0xFF1E7BF6),
                                                    size: 20,
                                                  ),
                                                )
                                              : CachedNetworkImage(
                                                  imageUrl: item.artworkUrl!,
                                                  cacheKey:
                                                      item.artworkCacheKey,
                                                  memCacheWidth: 120,
                                                  memCacheHeight: 120,
                                                  fit: BoxFit.cover,
                                                  errorWidget:
                                                      (
                                                        context,
                                                        url,
                                                        error,
                                                      ) => Container(
                                                        color: const Color(
                                                          0xFF22242D,
                                                        ),
                                                        child: const Icon(
                                                          Icons
                                                              .music_note_rounded,
                                                          color: Color(
                                                            0xFF1E7BF6,
                                                          ),
                                                          size: 20,
                                                        ),
                                                      ),
                                                ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13,
                                                color: Colors.white,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              item.artist ??
                                                  item.album ??
                                                  context.l10n.nowPlaying,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: Colors.white.withValues(
                                                  alpha: 0.55,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                            // Center Section: Playback Controls
                            Expanded(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  // Previous Button
                                  IconButton(
                                    tooltip: context.l10n.previousTrack,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    onPressed: service.previous,
                                    icon: const Icon(
                                      Icons.skip_previous_rounded,
                                      size: 20,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 4),

                                  // Big Blue Circular Play/Pause Button
                                  Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: () async {
                                        if (state.playing) {
                                          await service.pause();
                                        } else {
                                          await service.play();
                                        }
                                      },
                                      child: Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: const Color(0xFF1E7BF6),
                                          boxShadow: <BoxShadow>[
                                            BoxShadow(
                                              color: const Color(
                                                0xFF1E7BF6,
                                              ).withValues(alpha: 0.4),
                                              blurRadius: 8,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Icon(
                                          state.playing
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          size: 24,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),

                                  // Next Button
                                  IconButton(
                                    tooltip: context.l10n.nextTrack,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 32,
                                      height: 32,
                                    ),
                                    onPressed: service.next,
                                    icon: const Icon(
                                      Icons.skip_next_rounded,
                                      size: 20,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 4),

                                  // Favorite Heart
                                  StarButton(
                                    isStarred: isStarred,
                                    size: 18,
                                    onPressed: () async {
                                      try {
                                        await ref
                                            .read(starredProvider.notifier)
                                            .toggleSong(
                                              Song(
                                                id: item.id,
                                                title: item.title,
                                                artist: item.artist,
                                                album: item.album,
                                              ),
                                            );
                                      } catch (error) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                context.l10n.starFailed(
                                                  error.toString(),
                                                ),
                                              ),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                  ),

                                  // Repeat Mode Button
                                  if (isMedium) ...[
                                    IconButton(
                                      tooltip: _loopModeTooltip(
                                        context,
                                        state.loopMode,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 30,
                                            height: 30,
                                          ),
                                      onPressed: () {
                                        final nextMode = switch (state
                                            .loopMode) {
                                          AppLoopMode.off => AppLoopMode.all,
                                          AppLoopMode.all => AppLoopMode.one,
                                          AppLoopMode.one => AppLoopMode.off,
                                        };
                                        service.setLoopMode(nextMode);
                                      },
                                      icon: Icon(
                                        state.loopMode == AppLoopMode.one
                                            ? Icons.repeat_one_rounded
                                            : Icons.repeat_rounded,
                                        size: 18,
                                        color: state.loopMode != AppLoopMode.off
                                            ? const Color(0xFF1E7BF6)
                                            : Colors.white.withValues(
                                                alpha: 0.55,
                                              ),
                                      ),
                                    ),

                                    // Shuffle Button
                                    IconButton(
                                      tooltip: state.shuffle
                                          ? context.l10n.shuffleOff
                                          : context.l10n.shuffleOn,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 30,
                                            height: 30,
                                          ),
                                      onPressed: () =>
                                          service.setShuffle(!state.shuffle),
                                      icon: Icon(
                                        Icons.all_inclusive_rounded,
                                        size: 18,
                                        color: state.shuffle
                                            ? const Color(0xFF1E7BF6)
                                            : Colors.white.withValues(
                                                alpha: 0.55,
                                              ),
                                      ),
                                    ),
                                  ],

                                  // Queue Button
                                  IconButton(
                                    tooltip: context.l10n.queueTitle,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 30,
                                      height: 30,
                                    ),
                                    onPressed: () =>
                                        showQueuePanel(context, service),
                                    icon: Icon(
                                      Icons.queue_music_rounded,
                                      size: 19,
                                      color: Colors.white.withValues(
                                        alpha: 0.75,
                                      ),
                                    ),
                                  ),

                                  // Extra tools for desktop
                                  if (isDesktop) ...[
                                    IconButton(
                                      tooltip: context.l10n.sleepTimer,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 30,
                                            height: 30,
                                          ),
                                      onPressed: () =>
                                          showSleepTimerSheet(context),
                                      icon: Icon(
                                        Icons.bedtime_outlined,
                                        size: 17,
                                        color: Colors.white.withValues(
                                          alpha: 0.65,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: context.l10n.lyrics,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 30,
                                            height: 30,
                                          ),
                                      onPressed: () => context.push('/player'),
                                      icon: Icon(
                                        Icons.chat_bubble_outline_rounded,
                                        size: 17,
                                        color: Colors.white.withValues(
                                          alpha: 0.65,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),

                            // Right Section: Volume Slider & Fullscreen
                            if (!isCompact)
                              SizedBox(
                                width: 140,
                                child: Row(
                                  children: <Widget>[
                                    IconButton(
                                      tooltip: state.volume == 0
                                          ? context.l10n.unmute
                                          : context.l10n.mute,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 26,
                                            height: 26,
                                          ),
                                      onPressed: () {
                                        if (state.volume == 0) {
                                          service.setVolume(1.0);
                                        } else {
                                          service.setVolume(0.0);
                                        }
                                      },
                                      icon: Icon(
                                        state.volume == 0
                                            ? Icons.volume_off_rounded
                                            : state.volume < 0.5
                                            ? Icons.volume_down_rounded
                                            : Icons.volume_up_rounded,
                                        size: 17,
                                        color: Colors.white70,
                                      ),
                                    ),
                                    Expanded(
                                      child: SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          trackHeight: 2.5,
                                          thumbShape:
                                              const RoundSliderThumbShape(
                                                enabledThumbRadius: 4.5,
                                              ),
                                          overlayShape:
                                              const RoundSliderOverlayShape(
                                                overlayRadius: 8.0,
                                              ),
                                          activeTrackColor: const Color(
                                            0xFF1E7BF6,
                                          ),
                                          inactiveTrackColor: const Color(
                                            0xFF2C2E38,
                                          ),
                                          thumbColor: Colors.white,
                                        ),
                                        child: Slider(
                                          value: state.volume.clamp(0.0, 1.0),
                                          onChanged: (val) =>
                                              service.setVolume(val),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: context.l10n.fullscreenPlayer,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 26,
                                            height: 26,
                                          ),
                                      onPressed: () => context.push('/player'),
                                      icon: const Icon(
                                        Icons.open_in_full_rounded,
                                        size: 14,
                                        color: Colors.white60,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _buildCompactContent({
    required BuildContext context,
    required AudioPlayerService service,
    required PlayableItem item,
    required Duration? duration,
    required bool playing,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _PlaybackProgressBar(service: service, duration: duration),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Row(
                  children: <Widget>[
                    SizedBox.square(
                      dimension: 40,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: item.artworkUrl == null
                            ? Container(
                                color: const Color(0xFF22242D),
                                child: const Icon(
                                  Icons.music_note_rounded,
                                  color: Color(0xFF1E7BF6),
                                  size: 20,
                                ),
                              )
                            : CachedNetworkImage(
                                imageUrl: item.artworkUrl!,
                                cacheKey: item.artworkCacheKey,
                                memCacheWidth: 120,
                                memCacheHeight: 120,
                                fit: BoxFit.cover,
                                errorWidget: (context, url, error) => Container(
                                  color: const Color(0xFF22242D),
                                  child: const Icon(
                                    Icons.music_note_rounded,
                                    color: Color(0xFF1E7BF6),
                                    size: 20,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.artist ??
                                item.album ??
                                context.l10n.nowPlaying,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: playing ? context.l10n.pause : context.l10n.play,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 38,
                  height: 38,
                ),
                onPressed: () async {
                  if (playing) {
                    await service.pause();
                  } else {
                    await service.play();
                  }
                },
                icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 25,
                  color: Colors.white,
                ),
              ),
              IconButton(
                tooltip: context.l10n.nextTrack,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 38,
                  height: 38,
                ),
                onPressed: service.next,
                icon: const Icon(
                  Icons.skip_next_rounded,
                  size: 22,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _loopModeTooltip(BuildContext context, AppLoopMode mode) {
    return switch (mode) {
      AppLoopMode.off => context.l10n.loopOffShort,
      AppLoopMode.all => context.l10n.loopAllShort,
      AppLoopMode.one => context.l10n.loopOneShort,
    };
  }
}
