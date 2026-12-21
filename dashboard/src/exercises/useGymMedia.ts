import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { MessageKey } from '../i18n';
import type { MediaRepository } from './media';
import type { ExerciseLike, GymMedia, VideoRef } from './types';

export type MediaState =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly media: GymMedia };

/** Loads a gym's pictures and videos; `apply…` updates the copy after a save, without a new request. */
export function useGymMedia(repo: MediaRepository, gymId: string) {
  const [data, setData] = useState<MediaState>({ state: 'loading' });
  const token = useRef(0);

  const reload = useCallback(async () => {
    const mine = ++token.current;
    setData({ state: 'loading' });
    const result = await repo.load(gymId);
    if (mine !== token.current) return;
    setData(result.ok ? { state: 'ready', media: result.value } : { state: 'failed', failure: result.failure });
  }, [repo, gymId]);

  useEffect(() => {
    void reload();
    return () => {
      token.current++;
    };
  }, [reload]);

  const applyPictures = useCallback((exerciseId: string, publicIds: readonly string[]) => {
    setData((d) => {
      if (d.state !== 'ready') return d;
      const pictures = new Map(d.media.pictures);
      if (publicIds.length === 0) pictures.delete(exerciseId);
      else pictures.set(exerciseId, [...publicIds]);
      return { state: 'ready', media: { ...d.media, pictures } };
    });
  }, []);

  /** A shelf picture was deleted: the database took it out of every list, so the copy does too. */
  const applyPictureDeleted = useCallback((publicId: string) => {
    setData((d) => {
      if (d.state !== 'ready') return d;
      const pictures = new Map<string, readonly string[]>();
      for (const [exercise, list] of d.media.pictures) {
        const rest = list.filter((p) => p !== publicId);
        if (rest.length > 0) pictures.set(exercise, rest);
      }
      return { state: 'ready', media: { ...d.media, pictures } };
    });
  }, []);

  const applyVideo = useCallback((exerciseId: string, video: VideoRef | null) => {
    setData((d) => {
      if (d.state !== 'ready') return d;
      const videos = new Map(d.media.videos);
      if (video) videos.set(exerciseId, video);
      else videos.delete(exerciseId);
      return { state: 'ready', media: { ...d.media, videos } };
    });
  }, []);

  const applySteps = useCallback((exerciseId: string, has: boolean) => {
    setData((d) => {
      if (d.state !== 'ready') return d;
      const steps = new Set(d.media.steps);
      if (has) steps.add(exerciseId);
      else steps.delete(exerciseId);
      return { state: 'ready', media: { ...d.media, steps } };
    });
  }, []);

  return { data, reload, applyPictures, applyPictureDeleted, applyVideo, applySteps };
}

/** One fixed message per failure of a save; never the server's own text. */
export function saveFailureKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'offline':
      return 'media.errOffline';
    case 'forbidden':
      return 'media.errForbidden';
    case 'session_ended':
      return 'fail.session';
    case 'rate_limited':
      return 'fail.rateLimited';
    case 'conflict':
      if (failure.reason === 'too_many_pictures_in_gym') return 'media.errGymPictures';
      if (failure.reason === 'too_many_videos_in_gym') return 'media.errGymVideos';
      if (failure.reason === 'too_many_pictures') return 'pic.full';
      if (failure.reason === 'too_many_steps_in_gym') return 'media.errGymSteps';
      if (failure.reason === 'too_many_steps') return 'steps.max';
      return 'media.errInvalid';
    case 'invalid':
      return failure.reason === 'reload_needed' ? 'pic.reloadNeeded' : 'media.errInvalid';
    case 'not_found':
      return 'media.errInvalid';
    default:
      return 'media.errServer';
  }
}

/**
 * Exercises the members wrote into their plans. Quiet on purpose: when the
 * read fails the library is still there, so the list just has no extras.
 * `null` while loading.
 */
export function useCustomExercises(repo: MediaRepository, gymId: string): readonly ExerciseLike[] | null {
  const [list, setList] = useState<readonly ExerciseLike[] | null>(null);
  useEffect(() => {
    let alive = true;
    setList(null);
    void repo.customExercises(gymId).then((result) => {
      if (alive) setList(result.ok ? result.value : []);
    });
    return () => {
      alive = false;
    };
  }, [repo, gymId]);
  return list;
}
