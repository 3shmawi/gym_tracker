import { todayCheckIns } from '../desksync/checkin';
import { todayStats } from '../desksync/customers';
import { openRequestCount } from '../desksync/requests';
import { useLoad } from './hooks';
import type { PageEnv } from './pageEnv';
import { LoadingBlock, PageError } from './StateViews';
import { TodayView } from './TodayView';

const RECENT = 8;

/** Wires the Today page: the numbers and the last 8 check-ins, read again when data changes. */
export function TodayPage({ env, onCheckIn, onFollowup, onRequests }: { readonly env: PageEnv; readonly onCheckIn: () => void; readonly onFollowup: () => void; readonly onRequests: () => void }) {
  const { ctx } = env;
  const { state, retry } = useLoad(async () => ({ stats: await todayStats(ctx), recent: (await todayCheckIns(ctx)).rows.slice(0, RECENT), requests: await openRequestCount(ctx.store) }), [ctx.store, env.refresh]);
  if (state.kind === 'loading') return <LoadingBlock />;
  if (state.kind === 'error') return <PageError onRetry={retry} />;
  return <TodayView data={state.data} readOnly={env.readOnly} onNew={env.newMember} onCheckIn={onCheckIn} onFollowup={onFollowup} onRequests={onRequests} onOpenMember={env.openMember} />;
}
