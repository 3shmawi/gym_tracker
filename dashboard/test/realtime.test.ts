import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { signalKind, subscribeGymSignals } from '../src/core/realtime';

const GYM = 'b0000000-0000-4000-8000-000000000001';

function fakeClient(over: { channelThrows?: boolean; setAuthThrows?: boolean } = {}) {
  const calls: string[] = [];
  const handlers: ((message: unknown) => void)[] = [];
  const authListeners: ((event: string) => void)[] = [];
  const channel = {
    on: vi.fn((_type: string, _filter: unknown, handler: (message: unknown) => void) => {
      handlers.push(handler);
      return channel;
    }),
    subscribe: vi.fn(() => {
      calls.push('subscribe');
      return channel;
    }),
  };
  const client = {
    realtime: {
      setAuth: vi.fn(() => {
        calls.push('setAuth');
        if (over.setAuthThrows) throw new Error('no token');
        return Promise.resolve();
      }),
    },
    channel: vi.fn(() => {
      if (over.channelThrows) throw new Error('boom');
      return channel;
    }),
    removeChannel: vi.fn(() => Promise.resolve('ok')),
    auth: {
      onAuthStateChange: vi.fn((cb: (event: string) => void) => {
        authListeners.push(cb);
        return { data: { subscription: { unsubscribe: vi.fn() } } };
      }),
    },
  };
  const send = (payload: unknown) => {
    for (const h of handlers) h({ event: 'changed', payload });
  };
  return { client: client as unknown as SupabaseClient, raw: client, channel, calls, send, authListeners };
}
const flush = async () => {
  for (let i = 0; i < 5; i++) await Promise.resolve();
};

describe('subscribeGymSignals', () => {
  it('sets the auth, then joins one private channel per gym shared by all subscribers', async () => {
    const f = fakeClient();
    const a = vi.fn();
    const b = vi.fn();
    const stopA = subscribeGymSignals(f.client, GYM, a);
    const stopB = subscribeGymSignals(f.client, GYM, b);
    await flush();
    expect(f.calls).toEqual(['setAuth', 'subscribe']);
    expect(f.raw.channel).toHaveBeenCalledTimes(1);
    expect(f.raw.channel).toHaveBeenCalledWith(`gym:${GYM}`, { config: { private: true } });
    f.send({ kind: 'desk' });
    expect(a).toHaveBeenCalledWith('desk');
    expect(b).toHaveBeenCalledWith('desk');
    stopA();
    expect(f.raw.removeChannel).not.toHaveBeenCalled();
    f.send({ kind: 'plan' });
    expect(a).toHaveBeenCalledTimes(1);
    expect(b).toHaveBeenCalledTimes(2);
    stopB();
    stopB();
    expect(f.raw.removeChannel).toHaveBeenCalledTimes(1);
    expect(f.raw.removeChannel).toHaveBeenCalledWith(f.channel);
  });

  it('ignores unknown and hostile payloads', async () => {
    const f = fakeClient();
    const on = vi.fn();
    const stop = subscribeGymSignals(f.client, GYM, on);
    await flush();
    for (const p of [{ kind: 'nope' }, { kind: 5 }, { kind: 'x'.repeat(5000) }, {}, null, 'desk', [], { kind: ['desk'] }, { kind: '__proto__' }]) f.send(p);
    expect(on).not.toHaveBeenCalled();
    f.send({ kind: 'card', extra: 'ignored' });
    expect(on).toHaveBeenCalledWith('card');
    stop();
  });

  it('signalKind reads only { payload: { kind } }', () => {
    expect(signalKind({ payload: { kind: 'news' } })).toBe('news');
    expect(signalKind(undefined)).toBeNull();
    expect(signalKind({ payload: null })).toBeNull();
    expect(signalKind('news')).toBeNull();
  });

  it('refreshes the auth when the session refreshes', async () => {
    const f = fakeClient();
    const stop = subscribeGymSignals(f.client, GYM, vi.fn());
    await flush();
    f.authListeners[0]?.('TOKEN_REFRESHED');
    f.authListeners[0]?.('SIGNED_OUT');
    expect(f.raw.realtime.setAuth).toHaveBeenCalledTimes(2);
    stop();
  });

  it('leaving before the join finished never joins', async () => {
    const f = fakeClient();
    subscribeGymSignals(f.client, GYM, vi.fn())();
    await flush();
    expect(f.raw.channel).not.toHaveBeenCalled();
  });

  it('never throws to the caller', async () => {
    const bad = fakeClient({ channelThrows: true, setAuthThrows: true });
    let stop: () => void = () => undefined;
    expect(() => { stop = subscribeGymSignals(bad.client, GYM, vi.fn()); }).not.toThrow();
    await flush();
    expect(() => { stop(); }).not.toThrow();
    const broken = {} as unknown as SupabaseClient;
    expect(() => { subscribeGymSignals(broken, GYM, vi.fn())(); }).not.toThrow();
  });

  it('a throwing listener does not stop the others', async () => {
    const f = fakeClient();
    const ok = vi.fn();
    const s1 = subscribeGymSignals(f.client, GYM, () => { throw new Error('x'); });
    const s2 = subscribeGymSignals(f.client, GYM, ok);
    await flush();
    expect(() => { f.send({ kind: 'desk' }); }).not.toThrow();
    expect(ok).toHaveBeenCalled();
    s1();
    s2();
  });
});
