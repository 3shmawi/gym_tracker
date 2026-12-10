// Member photos: the customer row, the new-photo flow, the upload queue, the
// uploader (after a push) and the downloader.
import { TABLES } from '@desk-shared/rules';
import { describe, expect, it, vi } from 'vitest';
import { DeskApiError, type PushResult, type StatusResult } from '../../src/desksync/api';
import { anonymizeCustomer, createCustomer, getCustomer, listCustomers, setCustomerPhoto } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { anonymizeMember, downloadMissingPhotos, DOWNLOADS_PER_RUN, photoRetryAt, removeMemberPhoto, setMemberPhoto, uploadDuePhotos, UPLOADS_PER_RUN } from '../../src/desksync/photos';
import { DeskStore } from '../../src/desksync/store';
import { Syncer } from '../../src/desksync/sync';
import { actorOf, makeDesk, staffWith, type Desk } from './deskHelpers';
import { fakePhotos, JPEG } from './fakePhotos';
import { id } from './fixtures';
import { nodeSqliteDb } from './nodeDb';

const pid = (n: number): string => `0190a1b2-c3d4-7e5f-8a9b-${n.toString(16).padStart(12, '0')}`;

async function member(desk: Desk, name = 'Mona'): Promise<string> {
  return (await createCustomer(desk.ctx, desk.owner, { name })).id;
}

const outbox = async (desk: Desk): Promise<number> => (await desk.store.read<{ n: number }>('SELECT count(*) AS n FROM outbox'))[0]?.n ?? 0;
const photoOf = async (desk: Desk, customerId: string): Promise<string | null> => (await getCustomer(desk.store, customerId))?.photo_id ?? null;
const queued = async (desk: Desk): Promise<string[]> => [...(await desk.store.queuedPhotoIds())].sort();

describe('setCustomerPhoto', () => {
  it('writes the whole customer row with the new photo id and returns the old one', async () => {
    const desk = await makeDesk();
    const c = await member(desk);
    expect(await setCustomerPhoto(desk.ctx, desk.owner, c, pid(1))).toBeNull();
    expect(await photoOf(desk, c)).toBe(pid(1));
    const before = await outbox(desk);
    expect(await setCustomerPhoto(desk.ctx, desk.owner, c, pid(2))).toBe(pid(1));
    expect(await outbox(desk)).toBe(before + 1);
    expect(await setCustomerPhoto(desk.ctx, desk.owner, c, null)).toBe(pid(2));
    expect(await photoOf(desk, c)).toBeNull();
    // The update carries the whole row (name stays).
    const last = await desk.store.read<{ body: string }>('SELECT "row" AS body FROM outbox ORDER BY seq DESC LIMIT 1');
    expect(JSON.parse(last[0]?.body ?? '{}')).toMatchObject({ id: c, name: 'Mona', photo_id: null });
  });

  it('needs an active person, a live customer and a sane id', async () => {
    const desk = await makeDesk();
    const c = await member(desk);
    const gone = { ...staffWith('sell'), active: false };
    await expect(setCustomerPhoto(desk.ctx, actorOf(gone), c, pid(1))).rejects.toMatchObject({ code: 'forbidden' });
    await expect(setCustomerPhoto(desk.ctx, desk.owner, id(99), pid(1))).rejects.toMatchObject({ code: 'not_found' });
    await expect(setCustomerPhoto(desk.ctx, desk.owner, c, 'x'.repeat(65))).rejects.toMatchObject({ code: 'invalid' });
    await expect(setCustomerPhoto(desk.ctx, desk.owner, c, '')).rejects.toBeInstanceOf(DeskError);
    await anonymizeCustomer(desk.ctx, desk.owner, c);
    await expect(setCustomerPhoto(desk.ctx, desk.owner, c, pid(1))).rejects.toMatchObject({ code: 'not_found' });
  });

  it('lists a member with the photo id', async () => {
    const desk = await makeDesk();
    const c = await member(desk);
    await setCustomerPhoto(desk.ctx, desk.owner, c, pid(1));
    expect((await listCustomers(desk.ctx)).rows[0]?.photoId).toBe(pid(1));
  });
});

describe('the new-photo flow', () => {
  it('saves the file, queues it, writes the row, and a replaced photo is cleaned up', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    const c = await member(desk);
    const first = await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG(1));
    expect(await photoOf(desk, c)).toBe(first);
    expect([...photos.files.keys()]).toEqual([first]);
    expect(await queued(desk)).toEqual([first]);

    const second = await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG(2));
    expect(second).not.toBe(first); // a new id every time: a file is never overwritten
    expect(await photoOf(desk, c)).toBe(second);
    expect([...photos.files.keys()]).toEqual([second]);
    expect(await queued(desk)).toEqual([second]);
    expect(photos.files.get(second)).toEqual(JPEG(2));
  });

  it('removes the new file and its queue row when the row write fails', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    const c = await member(desk);
    await anonymizeCustomer(desk.ctx, desk.owner, c);
    await expect(setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG())).rejects.toMatchObject({ code: 'not_found' });
    expect(photos.files.size).toBe(0);
    expect(await queued(desk)).toEqual([]);
  });

  it('writes nothing when the file cannot be saved', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    photos.failSave = true;
    const c = await member(desk);
    const before = await outbox(desk);
    await expect(setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG())).rejects.toThrow();
    expect(await outbox(desk)).toBe(before);
    expect(await queued(desk)).toEqual([]);
    expect(await photoOf(desk, c)).toBeNull();
  });

  it('keeps the new photo when only the old file could not be deleted', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    const c = await member(desk);
    await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG(1));
    photos.failRemove = true;
    const second = await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG(2));
    expect(await photoOf(desk, c)).toBe(second);
    expect(photos.files.has(second)).toBe(true);
  });

  it('remove photo clears the row, the file and the queue row', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    const c = await member(desk);
    await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    await removeMemberPhoto(desk.ctx, photos, desk.owner, c);
    expect(await photoOf(desk, c)).toBeNull();
    expect(photos.files.size).toBe(0);
    expect(await queued(desk)).toEqual([]);
  });

  it('deleting a member (anonymize) deletes the local photo and its queue row', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    const c = await member(desk);
    const photo = await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    await anonymizeMember(desk.ctx, photos, desk.owner, c);
    expect((await getCustomer(desk.store, c))?.photo_id).toBeNull();
    expect(photos.files.has(photo)).toBe(false);
    expect(await queued(desk)).toEqual([]);
    // Again: nothing to do, no error.
    await anonymizeMember(desk.ctx, photos, desk.owner, c);
  });

  it('a refused anonymize (not the owner) leaves the photo alone', async () => {
    const desk = await makeDesk();
    const photos = fakePhotos();
    const c = await member(desk);
    const photo = await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    await expect(anonymizeMember(desk.ctx, photos, actorOf(staffWith('sell')), c)).rejects.toMatchObject({ code: 'owner_needed' });
    expect(photos.files.has(photo)).toBe(true);
    expect(await queued(desk)).toEqual([photo]);
  });
});

describe('the upload queue', () => {
  it('queues once, lists what is due oldest first, counts, bumps and unqueues', async () => {
    let now = 1000;
    const store = new DeskStore(nodeSqliteDb(), () => now);
    await store.queuePhoto(pid(1));
    now = 2000;
    await store.queuePhoto(pid(2));
    await store.queuePhoto(pid(2));
    expect(await store.photoQueueCount()).toBe(2);
    expect((await store.duePhotos(5000, 10)).map((r) => r.photo_id)).toEqual([pid(1), pid(2)]);
    expect(await store.duePhotos(5000, 1)).toHaveLength(1);
    await store.bumpPhoto(pid(1), 9000);
    expect((await store.duePhotos(5000, 10)).map((r) => r.photo_id)).toEqual([pid(2)]);
    expect((await store.duePhotos(9000, 10)).find((r) => r.photo_id === pid(1))?.tries).toBe(1);
    await store.unqueuePhoto(pid(1));
    expect(await store.photoQueueCount()).toBe(1);
  });

  it('is local only: never in the outbox, never a synced table', async () => {
    expect(Object.keys(TABLES)).not.toContain('photo_queue');
    const desk = await makeDesk();
    const before = await outbox(desk);
    await desk.store.queuePhoto(pid(1));
    await desk.store.bumpPhoto(pid(1), 5);
    expect(await outbox(desk)).toBe(before);
    // A pulled row for that table is ignored.
    expect(await desk.store.applyPulled([{ table: 'photo_queue', row: { id: 'x', photo_id: pid(9) } }])).toBe(0);
    expect(await queued(desk)).toEqual([pid(1)]);
  });

  it('retries after 1 minute, 5 minutes, 30 minutes, then every 2 hours', () => {
    const at = (tries: number): number => photoRetryAt(0, tries) / 60_000;
    expect([0, 1, 2, 3, 4, 10].map(at)).toEqual([1, 5, 30, 120, 120, 120]);
  });
});

const URL_FOR = (photo: string): string => `https://abc.supabase.co/storage/v1/object/upload/sign/desk-photos/g/${photo}.jpg?token=SECRET`;

// eslint-disable-next-line @typescript-eslint/require-await
async function uploadRig(now = 1_000_000) {
  const store = new DeskStore(nodeSqliteDb(), () => now);
  const photos = fakePhotos();
  const puts: string[] = [];
  const api = {
    photoPutUrl: vi.fn((req: { photo_id: string }) => {
      puts.push(req.photo_id);
      return Promise.resolve({ url: URL_FOR(req.photo_id), path: 'p' });
    }),
  };
  const send = vi.fn<typeof fetch>(() => Promise.resolve(new Response(null, { status: 200 })));
  const clock = { now };
  const run = () => uploadDuePhotos({ store, photos, api, fetch: send, clock: () => clock.now });
  return { store, photos, api, send, puts, run, clock };
}

describe('uploadDuePhotos', () => {
  it('PUTs the bytes as image/jpeg and unqueues the photo', async () => {
    const rig = await uploadRig();
    await rig.photos.save(pid(1), JPEG(7));
    await rig.store.queuePhoto(pid(1));
    expect(await rig.run()).toBe('done');
    expect(rig.send).toHaveBeenCalledTimes(1);
    const [url, init] = rig.send.mock.calls[0] ?? [];
    expect(url).toBe(URL_FOR(pid(1)));
    expect(init?.method).toBe('PUT');
    expect(init?.headers).toMatchObject({ 'content-type': 'image/jpeg' });
    expect(init?.body).toEqual(JPEG(7));
    expect(await rig.store.photoQueueCount()).toBe(0);
  });

  it('sends at most five per run', async () => {
    const rig = await uploadRig();
    for (let n = 1; n <= UPLOADS_PER_RUN + 2; n++) {
      await rig.photos.save(pid(n), JPEG(n));
      await rig.store.queuePhoto(pid(n));
    }
    await rig.run();
    expect(rig.send).toHaveBeenCalledTimes(UPLOADS_PER_RUN);
    expect(await rig.store.photoQueueCount()).toBe(2);
  });

  it('a photo whose file is gone is unqueued without a request', async () => {
    const rig = await uploadRig();
    await rig.store.queuePhoto(pid(1));
    await rig.run();
    expect(rig.api.photoPutUrl).not.toHaveBeenCalled();
    expect(await rig.store.photoQueueCount()).toBe(0);
  });

  it('a failure waits with a backoff, and the photo goes on the next due run', async () => {
    const rig = await uploadRig();
    await rig.photos.save(pid(1), JPEG());
    await rig.store.queuePhoto(pid(1));
    rig.send.mockResolvedValueOnce(new Response(null, { status: 500 }));
    await rig.run();
    expect(await rig.store.photoQueueCount()).toBe(1);
    expect(await rig.store.duePhotos(rig.clock.now, 5)).toEqual([]);
    expect(await rig.store.duePhotos(rig.clock.now + 60_000, 5)).toEqual([{ photo_id: pid(1), tries: 1 }]);
    rig.clock.now += 60_000;
    rig.send.mockResolvedValueOnce(new Response(null, { status: 500 }));
    await rig.run();
    expect(await rig.store.duePhotos(rig.clock.now + 4 * 60_000, 5)).toEqual([]);
    expect(await rig.store.duePhotos(rig.clock.now + 5 * 60_000, 5)).toHaveLength(1);
  });

  it('a dead network stops the run after bumping that photo', async () => {
    const rig = await uploadRig();
    for (const n of [1, 2]) {
      await rig.photos.save(pid(n), JPEG());
      await rig.store.queuePhoto(pid(n));
    }
    rig.send.mockRejectedValue(new TypeError('offline'));
    await rig.run();
    expect(rig.send).toHaveBeenCalledTimes(1);
    expect(await rig.store.photoQueueCount()).toBe(2);
  });

  it('a 402 (Cloud ended) stops the uploads and keeps the queue', async () => {
    const rig = await uploadRig();
    for (const n of [1, 2]) {
      await rig.photos.save(pid(n), JPEG());
      await rig.store.queuePhoto(pid(n));
    }
    rig.api.photoPutUrl.mockRejectedValueOnce(new DeskApiError(402, 'cloud_expired'));
    expect(await rig.run()).toBe('cloud_expired');
    expect(rig.send).not.toHaveBeenCalled();
    expect(await rig.store.photoQueueCount()).toBe(2);
    // Not bumped: it is tried again as soon as Cloud is back.
    expect(await rig.store.duePhotos(rig.clock.now, 5)).toHaveLength(2);
  });

  it('treats 409 (already there) as done', async () => {
    const rig = await uploadRig();
    await rig.photos.save(pid(1), JPEG());
    await rig.store.queuePhoto(pid(1));
    rig.send.mockResolvedValueOnce(new Response(null, { status: 409 }));
    await rig.run();
    expect(await rig.store.photoQueueCount()).toBe(0);
  });
});

const NOW = 1_800_000_000_000;
const DESK = '0194a1b2-0000-7000-8000-0000000000d0';

class Api {
  log: string[] = [];
  pushes = 0;
  push = (req: { txs: { tx_id: string }[] }): Promise<PushResult> => {
    this.pushes += 1;
    this.log.push('push');
    return Promise.resolve({ server_time: 1, chain_seq: 0, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) });
  };
  pull = (): Promise<{ rows: { table: string; row: Record<string, unknown> }[]; through: number }> => {
    this.log.push('pull');
    return Promise.resolve({ rows: [], through: 0 });
  };
  status = (): Promise<StatusResult> => Promise.resolve({ desk_state: 'active', license: 'trial', cloud_until: null, needs_full_upload: false, keys: [], server_time: NOW, unseen_alerts: 0 });
  photoPutUrl = (req: { photo_id: string }) => {
    this.log.push(`put-url:${req.photo_id}`);
    return Promise.resolve({ url: URL_FOR(req.photo_id), path: 'p' });
  };
  photoGetUrl = vi.fn((req: { photo_id: string }) => {
    this.log.push(`get-url:${req.photo_id}`);
    return Promise.resolve({ url: `https://abc.supabase.co/storage/v1/object/sign/desk-photos/g/${req.photo_id}.jpg?token=SECRET`, path: 'p' });
  });
}

async function syncRig() {
  const desk = await makeDesk();
  await desk.store.setMeta('desk_id', DESK);
  await desk.store.setMeta('pulled_through', '0');
  const api = new Api();
  const photos = fakePhotos();
  const send = vi.fn<typeof fetch>((_url, init) => {
    api.log.push(`${init?.method ?? 'GET'}-file`);
    return Promise.resolve(new Response(init?.method === 'PUT' ? null : (JPEG(3) as BodyInit), { status: 200 }));
  });
  const syncer = new Syncer({ store: desk.store, api, photos, fetch: send, clock: () => NOW });
  return { desk, api, photos, send, syncer };
}

describe('the syncer and photos', () => {
  it('uploads a photo only after the push (and pull) that carries its customer row', async () => {
    const { desk, api, photos, syncer } = await syncRig();
    const c = await member(desk);
    const photo = await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    await syncer.refresh();
    expect(syncer.getStatus().photosPending).toBe(1);
    await syncer.runOnce();
    expect(api.log).toEqual(['push', 'pull', `put-url:${photo}`, 'PUT-file']);
    expect(await desk.store.photoQueueCount()).toBe(0);
    expect(syncer.getStatus().photosPending).toBe(0);
  });

  it('does not upload when the push failed', async () => {
    const { desk, api, photos, syncer } = await syncRig();
    const c = await member(desk);
    await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    api.push = () => Promise.reject(new DeskApiError(0, 'network'));
    await syncer.runOnce();
    expect(api.log.some((l) => l.startsWith('put-url'))).toBe(false);
    expect(await desk.store.photoQueueCount()).toBe(1);
  });

  it('downloads only the missing photos of live members', async () => {
    const { desk, api, photos, syncer } = await syncRig();
    const have = await member(desk, 'Have');
    const lacks = await member(desk, 'Lacks');
    const deleted = await member(desk, 'Deleted');
    await setCustomerPhoto(desk.ctx, desk.owner, have, pid(1));
    await setCustomerPhoto(desk.ctx, desk.owner, lacks, pid(2));
    await setCustomerPhoto(desk.ctx, desk.owner, deleted, pid(4));
    await anonymizeCustomer(desk.ctx, desk.owner, deleted);
    await photos.save(pid(1), JPEG());
    await syncer.runOnce();
    const asked = api.photoGetUrl.mock.calls.map(([req]) => req.photo_id);
    expect(asked).toEqual([pid(2)]);
    expect([...photos.files.keys()].sort()).toEqual([pid(1), pid(2)]);
    expect(syncer.getStatus().photosFetched).toBe(1);
  });

  it('never fetches a photo that is still waiting in the upload queue', async () => {
    const { desk, photos } = await syncRig();
    const c = await member(desk);
    await setCustomerPhoto(desk.ctx, desk.owner, c, pid(3));
    await desk.store.queuePhoto(pid(3));
    const get = vi.fn(() => Promise.reject(new Error('unused')));
    expect(await downloadMissingPhotos({ store: desk.store, photos, api: { photoGetUrl: get }, notFound: new Set() })).toBe(0);
    expect(get).not.toHaveBeenCalled();
  });

  it('remembers a 404 for this run and does not ask again', async () => {
    const { desk, api, photos, send, syncer } = await syncRig();
    const c = await member(desk);
    await setCustomerPhoto(desk.ctx, desk.owner, c, pid(5));
    send.mockImplementation(() => Promise.resolve(new Response('{}', { status: 404 })));
    await syncer.runOnce();
    await syncer.runOnce();
    expect(api.photoGetUrl).toHaveBeenCalledTimes(1);
    expect(photos.files.size).toBe(0);
  });

  it('fetches at most ten per run', async () => {
    const { desk, api, syncer } = await syncRig();
    for (let n = 1; n <= DOWNLOADS_PER_RUN + 3; n++) {
      const c = await member(desk, `M${String(n)}`);
      await setCustomerPhoto(desk.ctx, desk.owner, c, pid(100 + n));
    }
    await syncer.runOnce();
    expect(api.photoGetUrl).toHaveBeenCalledTimes(DOWNLOADS_PER_RUN);
    await syncer.runOnce();
    expect(api.photoGetUrl).toHaveBeenCalledTimes(DOWNLOADS_PER_RUN + 3);
  });

  it('a hostile photo id from the server is never turned into a path and is remembered as missing', async () => {
    const { desk, photos } = await syncRig();
    const c = await member(desk);
    await desk.db.tx([{ sql: 'UPDATE customers SET photo_id = ? WHERE id = ?', params: ['../x', c] }]);
    const notFound = new Set<string>();
    const get = vi.fn(() => Promise.reject(new DeskApiError(400, 'bad_request')));
    await downloadMissingPhotos({ store: desk.store, photos, api: { photoGetUrl: get }, notFound });
    expect(notFound.has('../x')).toBe(true);
    await downloadMissingPhotos({ store: desk.store, photos, api: { photoGetUrl: get }, notFound });
    expect(get).toHaveBeenCalledTimes(1);
    // And the Rust-side rules reject it too (fake mirrors them).
    await expect(photos.read('../x')).rejects.toBe('bad_id');
    await expect(photos.save('../x', JPEG())).rejects.toThrow('bad_id');
  });

  it('calls the api methods on the api itself (a class instance keeps its state in this)', async () => {
    const { desk, photos, send } = await syncRig();
    const c = await member(desk);
    await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    const seen: string[] = [];
    const proto = {
      puts: seen,
      photoPutUrl(this: { puts: string[] }, req: { photo_id: string }) {
        this.puts.push(req.photo_id);
        return Promise.resolve({ url: URL_FOR(req.photo_id), path: 'p' });
      },
      photoGetUrl(this: { puts: string[] }) {
        this.puts.push('get');
        return Promise.reject(new DeskApiError(404, 'not_found'));
      },
    };
    const base = new Api();
    const api = Object.assign(Object.create(proto) as typeof proto, { push: base.push, pull: base.pull, status: base.status });
    const syncer = new Syncer({ store: desk.store, api, photos, fetch: send, clock: () => NOW });
    await syncer.runOnce();
    expect(seen).toHaveLength(1);
    expect(syncer.getStatus().photosPending).toBe(0);
  });

  it('never puts a signed URL or photo bytes in a thrown error or status', async () => {
    const { desk, photos, syncer, send } = await syncRig();
    const c = await member(desk);
    await setMemberPhoto(desk.ctx, photos, desk.owner, c, JPEG());
    send.mockRejectedValue(new TypeError('offline'));
    await syncer.runOnce();
    const dump = JSON.stringify(syncer.getStatus());
    expect(dump).not.toContain('SECRET');
    expect(dump).not.toContain('token');
  });
});
