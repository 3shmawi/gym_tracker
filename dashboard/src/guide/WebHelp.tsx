import { navigate, parsePath } from '../app/router';
import type { ManagedGym } from '../gyms/gyms';
import { OWNER_ACTIONS, type OwnerGuideAction } from './actions';
import { OwnerHelp } from './HelpHost';
import { offeredOwnerActions } from './offered';
import { pulseTarget } from './pulse';
import { suggestedOwner } from './suggested';

/** The captain web dashboard's help for this gym: what this person may do, opened on the real page. */
export function WebHelp({ gym, nutrition, onClose }: { readonly gym: ManagedGym; readonly nutrition: boolean; readonly onClose: () => void }) {
  const offered = offeredOwnerActions(gym, nutrition);
  const suggested = suggestedOwner(parsePath(window.location.pathname, window.location.search).name, offered);
  const open = (action: OwnerGuideAction): void => {
    const def = OWNER_ACTIONS.find((candidate) => candidate.id === action);
    if (def === undefined) return;
    onClose();
    navigate(def.route(gym.id));
    if (def.target !== undefined) pulseTarget(def.target);
  };
  return <OwnerHelp offered={offered} suggested={suggested} onOpen={open} onClose={onClose} />;
}
