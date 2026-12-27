import type { ComponentChildren } from 'preact';
import { useCallback, useEffect, useLayoutEffect, useRef } from 'preact/hooks';
import { cancelCeremony } from '../core/passkeys.ts';
import { Icon, type IconName } from './icons.tsx';

export type Tone = 'ok' | 'info' | 'warn' | 'danger';

export function Button(props: {
  children: ComponentChildren;
  onClick?: () => void;
  icon?: IconName;
  kind?: 'primary' | 'danger' | 'quiet';
  full?: boolean;
  busy?: boolean;
  disabled?: boolean;
  submit?: boolean;
  label?: string;
  testid?: string;
  describedBy?: string | undefined;
}) {
  const { kind, full, busy, icon } = props;
  return (
    <button
      type={props.submit ? 'submit' : 'button'}
      class={`btn${kind ? ` btn-${kind}` : ''}${full ? ' btn-full' : ''}`}
      disabled={busy === true || props.disabled === true}
      aria-busy={busy ? 'true' : undefined}
      aria-label={props.label}
      aria-describedby={props.describedBy}
      data-testid={props.testid}
      onClick={props.onClick}
    >
      {busy ? <span class="spinner" aria-hidden="true" /> : icon && <Icon name={icon} />}
      <span class="btn-text">{props.children}</span>
    </button>
  );
}

/** The screen's one h1; it takes the focus when the screen appears. */
export function Title({ children }: { children: ComponentChildren }) {
  const ref = useRef<HTMLHeadingElement>(null);
  useLayoutEffect(() => {
    ref.current?.focus();
  }, []);
  return (
    <h1 ref={ref} tabIndex={-1}>
      {children}
    </h1>
  );
}

export function Banner({ tone, icon, title, children, action, testid }: { tone: Tone; icon: IconName; title: string; children?: ComponentChildren; action?: ComponentChildren; testid?: string }) {
  return (
    <div class={`banner tone-${tone}`} role="status" data-testid={testid}>
      <span class="banner-icon">
        <Icon name={icon} />
      </span>
      <div class="banner-body">
        <p class="strong">{title}</p>
        {children && <p class="cap">{children}</p>}
      </div>
      {action}
    </div>
  );
}

/** Always in the page, so that a new error is announced. */
export function ErrorText({ text }: { text: string | null }) {
  return (
    <div role="alert" class="error-slot">
      {text && (
        <p class="error">
          <Icon name="alert" />
          <span>{text}</span>
        </p>
      )}
    </div>
  );
}

export function Tile({ tone, icon, big }: { tone: Tone; icon: IconName; big?: boolean }) {
  return (
    <span class={`tile tone-${tone}${big ? ' tile-big' : ''}`}>
      <Icon name={icon} large={big === true} />
    </span>
  );
}

export function Item({ tone, icon, title, children, action }: { tone: Tone; icon: IconName; title: ComponentChildren; children?: ComponentChildren; action?: ComponentChildren }) {
  return (
    <li class="item">
      <Tile tone={tone} icon={icon} />
      <div class="item-body">
        <div class="strong">{title}</div>
        <div class="cap">{children}</div>
      </div>
      {action}
    </li>
  );
}

/** A native modal dialog; focus goes back to what opened it. */
export function Dialog({ title, onClose, children }: { title: ComponentChildren; onClose: () => void; children: ComponentChildren }) {
  const ref = useRef<HTMLDialogElement>(null);
  useLayoutEffect(() => {
    const opener = document.activeElement as HTMLElement | null;
    const dialog = ref.current;
    dialog?.showModal();
    return () => {
      dialog?.close();
      const back = opener?.isConnected && !(opener as HTMLButtonElement).disabled ? opener : document.querySelector('h1');
      back?.focus();
    };
  }, []);
  return (
    <dialog
      ref={ref}
      class="dialog"
      aria-labelledby="dialog-title"
      onCancel={(event) => {
        event.preventDefault();
        onClose();
      }}
      onClose={onClose}
    >
      <h2 id="dialog-title">{title}</h2>
      {children}
    </dialog>
  );
}

/** Answers false once the screen is gone: a late answer is then ignored. Its passkey prompt is closed. */
export function useAlive(): () => boolean {
  const alive = useRef(true);
  useEffect(() => {
    alive.current = true;
    return () => {
      alive.current = false;
      cancelCeremony();
    };
  }, []);
  return useCallback(() => alive.current, []);
}
