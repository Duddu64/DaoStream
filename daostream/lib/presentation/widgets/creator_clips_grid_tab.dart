import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/video_feed_controller.dart';
import '../screens/reels_screen.dart';

/// Grade vertical 3 colunas (9:16) exibindo os Clipes / Vídeos **NIP-71**
/// publicados por um criador em `ProfileScreen` e `UserProfileScreen`.
class CreatorClipsGridTab extends ConsumerWidget {
  final String pubKeyHex;
  final bool isOwnProfile;

  const CreatorClipsGridTab({
    super.key,
    required this.pubKeyHex,
    this.isOwnProfile = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final videosAsync = ref.watch(userVideosProvider(pubKeyHex));
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return videosAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Erro ao carregar clipes: $err')),
      data: (videos) {
        if (videos.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.video_library_outlined,
                    size: 42,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Nenhum clipe publicado ainda',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isOwnProfile
                        ? 'Toque no botão + na barra inferior para publicar seu primeiro clipe NIP-71.'
                        : 'Este criador ainda não publicou clipes NIP-71 nos relays.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.all(6),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 9 / 16,
          ),
          itemCount: videos.length,
          itemBuilder: (context, index) {
            final clip = videos[index];
            return ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ReelsScreen(
                        initialVideoId: clip.id,
                        overrideVideos: videos,
                      ),
                    ),
                  );
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (clip.posterUrl != null && clip.posterUrl!.isNotEmpty)
                      Image.network(
                        clip.posterUrl!,
                        fit: BoxFit.cover,
                        cacheWidth: 420,
                        errorBuilder: (_, _, _) => const _ClipTileFallback(),
                      )
                    else
                      const _ClipTileFallback(),
                    const Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black87],
                            stops: [0.55, 1.0],
                          ),
                        ),
                      ),
                    ),
                    const Center(
                      child: Icon(
                        Icons.play_circle_fill_rounded,
                        color: Colors.white70,
                        size: 32,
                      ),
                    ),
                    if (clip.formattedDuration.isNotEmpty)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            clip.formattedDuration,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 6,
                      right: 6,
                      bottom: 6,
                      child: Text(
                        clip.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ClipTileFallback extends StatelessWidget {
  const _ClipTileFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A2030), Color(0xFF0C0F17)],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.movie_creation_outlined,
        color: Colors.white.withValues(alpha: 0.25),
        size: 30,
      ),
    );
  }
}
