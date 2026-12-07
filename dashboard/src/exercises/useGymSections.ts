import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { MessageKey } from '../i18n';
import type { GymSectionsData, GymSectionsRepository } from './gymSections';

export type GymSectionsState =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly data: GymSectionsData };

/**
 * Loads a gym's own sections, exercises and placements. `reload()` shows the
 * loading state; `refresh()` swaps the data in quietly (after a save).
 * A failure here never breaks a page that also has the built-in sections:
 * those pages show the phase 1 layout and a small retry.
 */
export function useGymSections(repo: GymSectionsRepository, gymId: string) {
  const [state, setState] = useState<GymSectionsState>({ state: 'loading' });
  const token = useRef(0);

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setState({ state: 'loading' });
      const result = await repo.load(gymId);
      if (mine !== token.current) return;
      if (result.ok) setState({ state: 'ready', data: result.value });
      else if (!quiet) setState({ state: 'failed', failure: result.failure });
    },
    [repo, gymId],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  const reload = useCallback(() => load(false), [load]);
  const refresh = useCallback(() => load(true), [load]);
  return { state, reload, refresh };
}

/** One fixed message per failure of a change; never the server's own text. */
export function gymSectionsFailureKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'offline':
      return 'gs.errOffline';
    case 'forbidden':
      return 'gs.errForbidden';
    case 'session_ended':
      return 'fail.session';
    case 'rate_limited':
      return 'fail.rateLimited';
    case 'not_found':
      return 'gs.errNotFound';
    case 'conflict':
      if (failure.reason === 'too_many_sections') return 'gs.limitSections';
      if (failure.reason === 'too_many_gym_exercises') return 'gs.limitExercises';
      if (failure.reason === 'too_many_placements') return 'gs.limitPlacements';
      return 'gs.errInvalid';
    case 'invalid':
      if (failure.reason === 'section_not_empty') return 'gs.notEmpty';
      return 'gs.errInvalid';
    default:
      return 'gs.errServer';
  }
}
