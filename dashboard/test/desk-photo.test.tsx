// Member photos on the desk: the capture and encode logic, the Photo dialog,
// the panel, the check-in card, the list, the card sheet and the Backup line.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { CardSheet } from '../src/desk/CardView';
import { DeskApp } from '../src/desk/DeskApp';
import { PhotoAvatar, PHOTO_CACHE_MAX, photoCacheSize, PhotosContext, resetPhotoCache, usePhotoUrl } from '../src/desk/PhotoAvatar';
import { PhotoDialog } from '../src/desk/PhotoDialog';
import {
  cameraFailure,
  centredSquare,
  encodeSquare,
  MAX_FILE_BYTES,
  MAX_PHOTO_BYTES,
  PHOTO_SIZE,
  photoFromFile,
  PhotoError,
  QUALITY_STEPS,
  type CanvasLike,
  type DecodeDeps,
} from '../src/desk/photoCapture';
import { anonymizeMember, setMemberPhoto } from '../src/desksync/photos';
import { addMember, button, click, ctxFor, makeRig, mount, OWNER, OWNER_PIN, q, root, settle, show, signIn, text, unmount, type Rig } from './deskHarness';
import { fakeCamera, fakePhotos, JPEG } from './desksync/fakePhotos';

let urls = 0;
const revoked: string[] = [];

beforeEach(() => {
  mount();
  vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] });
  window.location.hash = '';
  resetPhotoCache();
  urls = 0;
  revoked.length = 0;
  URL.createObjectURL = vi.fn(() => `blob:fake/${String(++urls)}`);
  URL.revokeObjectURL = vi.fn((url: string) => {
    revoked.push(url);
  });
});
afterEach(() => {
  unmount();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

// ---- the capture logic, with a fake canvas ----------------------------------------------------

/** A canvas whose JPEG size depends on the quality: `sizeAt(quality)` bytes. */
function fakeCanvas(sizeAt: (quality: number) => number) {
  const qualities: number[] = [];
  const draws: number[][] = [];
  const canvas: CanvasLike = {
    getContext: () => ({
      drawImage: (_image, ...rest) => {
        draws.push(rest);
      },
    }),
    toBlob: (callback, type, quality) => {
      qualities.push(quality);
      expect(type).toBe('image/jpeg');
      callback(new Blob([new Uint8Array(sizeAt(quality)).fill(0xff)], { type }));
    },
  };
  return { deps: { makeCanvas: () => canvas }, qualities, draws };
}

const KB = 1024;
const SOURCE = {} as CanvasImageSource;

describe('encodeSquare', () => {
  it('crops the centred largest square onto 480 x 480', async () => {
    const { deps, draws } = fakeCanvas(() => 10 * KB);
    const photo = await encodeSquare(SOURCE, 1280, 720, deps);
    expect(draws).toEqual([[280, 0, 720, 720, 0, 0, PHOTO_SIZE, PHOTO_SIZE]]);
    expect(photo).toMatchObject({ width: 480, height: 480 });
    expect(photo.bytes).toHaveLength(10 * KB);
    expect(centredSquare(600, 1000)).toEqual({ sx: 0, sy: 200, side: 600 });
  });

  it('starts at 0.85 and stops at the first size that fits in 80 KB', async () => {
    const { deps, qualities } = fakeCanvas((q) => (q >= 0.8 ? 120 * KB : q >= 0.7 ? 90 * KB : 60 * KB));
    const photo = await encodeSquare(SOURCE, 640, 480, deps);
    expect(qualities).toEqual([0.85, 0.75, 0.65]);
    expect(photo.bytes.length).toBe(60 * KB);
    expect(photo.bytes.length).toBeLessThanOrEqual(MAX_PHOTO_BYTES);
  });

  it('steps down by 0.1 to 0.45 and then says the photo is too large', async () => {
    const { deps, qualities } = fakeCanvas(() => 200 * KB);
    await expect(encodeSquare(SOURCE, 640, 480, deps)).rejects.toMatchObject({ code: 'too_large' });
    expect(qualities).toEqual([...QUALITY_STEPS]);
    expect(qualities).toEqual([0.85, 0.75, 0.65, 0.55, 0.45]);
  });

  it('accepts exactly 80 KB, refuses a missing canvas or an empty picture', async () => {
    expect((await encodeSquare(SOURCE, 10, 10, fakeCanvas(() => MAX_PHOTO_BYTES).deps)).bytes).toHaveLength(MAX_PHOTO_BYTES);
    await expect(encodeSquare(SOURCE, 0, 10, fakeCanvas(() => 1).deps)).rejects.toBeInstanceOf(PhotoError);
    await expect(encodeSquare(SOURCE, 10, 10, { makeCanvas: () => ({ getContext: () => null, toBlob: () => undefined }) })).rejects.toMatchObject({ code: 'encode_failed' });
  });
});

describe('photoFromFile', () => {
  const decoder = (fail = false): { codec: DecodeDeps; closed: () => number; decoded: () => number } => {
    let closed = 0;
    let decoded = 0;
    const { deps } = fakeCanvas(() => 20 * KB);
    return {
      codec: {
        ...deps,
        decode: () => {
          decoded += 1;
          return fail ? Promise.reject(new Error('bad image')) : Promise.resolve({ bitmap: SOURCE, width: 800, height: 600, close: () => { closed += 1; } });
        },
      },
      closed: () => closed,
      decoded: () => decoded,
    };
  };
  const file = (type: string, size = 100): File => {
    const f = new File([new Uint8Array(1)], 'x', { type });
    Object.defineProperty(f, 'size', { value: size });
    return f;
  };

  it('decodes a JPEG or PNG, crops and encodes, and releases the bitmap', async () => {
    for (const type of ['image/jpeg', 'image/png']) {
      const d = decoder();
      const photo = await photoFromFile(file(type), d.codec);
      expect(photo.bytes).toHaveLength(20 * KB);
      expect(d.closed()).toBe(1);
    }
  });

  it('refuses a file over 10 MB before decoding it', async () => {
    const d = decoder();
    await expect(photoFromFile(file('image/jpeg', MAX_FILE_BYTES + 1), d.codec)).rejects.toMatchObject({ code: 'file_too_big' });
    await expect(photoFromFile(file('image/jpeg', 20 * 1024 * 1024), d.codec)).rejects.toMatchObject({ code: 'file_too_big' });
    expect(d.decoded()).toBe(0);
    await photoFromFile(file('image/jpeg', MAX_FILE_BYTES), d.codec);
  });

  it('refuses what is not a JPEG or PNG, and what does not really decode', async () => {
    const d = decoder();
    for (const type of ['text/html', 'image/svg+xml', 'application/pdf', '']) {
      await expect(photoFromFile(file(type), d.codec)).rejects.toMatchObject({ code: 'not_image' });
    }
    expect(d.decoded()).toBe(0);
    await expect(photoFromFile(file('image/jpeg'), decoder(true).codec)).rejects.toMatchObject({ code: 'not_image' });
  });
});

describe('cameraFailure', () => {
  it('maps the browser errors to the three states', () => {
    expect(cameraFailure({ name: 'NotFoundError' })).toBe('none');
    expect(cameraFailure({ name: 'NotAllowedError' })).toBe('blocked');
    expect(cameraFailure({ name: 'SecurityError' })).toBe('blocked');
    expect(cameraFailure({ name: 'NotReadableError' })).toBe('error');
    expect(cameraFailure('weird')).toBe('error');
    expect(cameraFailure(null)).toBe('error');
  });
});

// ---- the Photo dialog -------------------------------------------------------------------------

const codecFor = (sizeAt: (q: number) => number = () => 30 * KB): DecodeDeps => ({ ...fakeCanvas(sizeAt).deps, decode: () => Promise.resolve({ bitmap: SOURCE, width: 640, height: 480, close: () => undefined }) });

function videoSize(width = 1280, height = 720): void {
  Object.defineProperty(HTMLVideoElement.prototype, 'videoWidth', { configurable: true, get: () => width });
  Object.defineProperty(HTMLVideoElement.prototype, 'videoHeight', { configurable: true, get: () => height });
}

async function openDialog(camera = fakeCamera(), codec = codecFor()) {
  videoSize();
  const used: Uint8Array[] = [];
  const cancelled = { n: 0 };
  const state = { fail: false };
  await show(
    <PhotoDialog
      camera={camera}
      name="Mona Ali"
      barcode="A00000001"
      codec={codec}
      onUse={(bytes) => {
        if (state.fail) return Promise.reject(new Error('io'));
        used.push(bytes);
        return Promise.resolve();
      }}
      onCancel={() => {
        cancelled.n += 1;
      }}
    />,
    'en',
  );
  return { camera, used, cancelled, state };
}

const dlg = (): HTMLElement => q('[role=dialog]');
const keydown = async (key: string, target: EventTarget = document.body): Promise<void> => {
  await act(() => {
    target.dispatchEvent(new KeyboardEvent('keydown', { key, code: key === ' ' ? 'Space' : key, bubbles: true, cancelable: true }));
  });
  await settle();
};

describe('the Photo dialog', () => {
  it('shows the name and barcode, the live preview, the guide and the note', async () => {
    await openDialog();
    expect(dlg().querySelector('#dk-ph-title')?.textContent).toBe('Member photo');
    expect(dlg().querySelector('#dk-ph-title .acc')?.textContent).toBe('photo');
    expect(dlg().querySelector('.dk-ph-kicker')?.textContent).toContain('Mona Ali');
    expect(dlg().querySelector('.dk-ph-kicker')?.textContent).toContain('A00000001');
    expect(dlg().querySelector('video')).not.toBeNull();
    expect(dlg().querySelector('.dk-ph-guide')).not.toBeNull();
    expect(dlg().textContent).toContain('kept on this PC and sent encrypted to the backup');
    expect(button('Take').disabled).toBe(false);
    // One camera: no picker.
    expect(dlg().querySelector('select')).toBeNull();
  });

  it('takes the photo, shows 480 x 480 and its size, retakes, and uses it', async () => {
    const { used } = await openDialog();
    await click(button('Take'));
    expect(dlg().querySelector('.dk-ph-thumb')).not.toBeNull();
    expect(dlg().textContent).toContain('480 × 480 · 30 KB');
    await click(button('Retake'));
    expect(dlg().querySelector('video')).not.toBeNull();
    await click(button('Take'));
    await click(button('Use photo'));
    expect(used).toHaveLength(1);
    expect(used[0]).toHaveLength(30 * KB);
  });

  it('Space takes, Enter uses', async () => {
    const { used } = await openDialog();
    await keydown(' ');
    expect(dlg().querySelector('.dk-ph-thumb')).not.toBeNull();
    await keydown('Enter');
    expect(used).toHaveLength(1);
  });

  it('Esc closes (cancel) and nothing is used', async () => {
    const { used, cancelled } = await openDialog();
    await keydown('Escape');
    expect(cancelled.n).toBe(1);
    expect(used).toHaveLength(0);
  });

  it('shows a too-large photo as an error and stays on the camera', async () => {
    const { used } = await openDialog(fakeCamera(), codecFor(() => 500 * KB));
    await click(button('Take'));
    expect(dlg().querySelector('[role=alert]')?.textContent).toContain('too large');
    expect(dlg().querySelector('.dk-ph-thumb')).toBeNull();
    expect(used).toHaveLength(0);
  });

  it('a failed save keeps the photo and says so', async () => {
    const { state, used } = await openDialog();
    state.fail = true;
    await click(button('Take'));
    await click(button('Use photo'));
    expect(dlg().querySelector('[role=alert]')?.textContent).toContain('Could not save');
    expect(dlg().querySelector('.dk-ph-thumb')).not.toBeNull();
    state.fail = false;
    await click(button('Use photo'));
    expect(used).toHaveLength(1);
  });

  it('lists the cameras and switches: the old stream is stopped first', async () => {
    const camera = fakeCamera([
      { deviceId: 'a', label: 'Front' },
      { deviceId: 'b', label: 'Desk cam' },
    ]);
    await openDialog(camera);
    const select = q<HTMLSelectElement>('#dk-ph-camera');
    expect([...select.options].map((o) => o.textContent)).toEqual(['Front', 'Desk cam']);
    await act(() => {
      select.value = 'b';
      select.dispatchEvent(new Event('change', { bubbles: true }));
    });
    await settle();
    expect(camera.opened).toEqual([null, 'b']);
    expect(camera.stopped).toBe(1);
  });

  it('stops every track when it closes', async () => {
    const { camera } = await openDialog();
    expect(camera.tracks).toBe(1);
    expect(camera.stopped).toBe(0);
    unmount();
    expect(camera.stopped).toBe(camera.tracks);
    mount();
  });

  it('revokes the preview of a taken photo when it closes', async () => {
    await openDialog();
    await click(button('Take'));
    unmount();
    expect(revoked.length).toBeGreaterThan(0);
    mount();
  });

  it.each([
    ['NotFoundError', 'No camera found'],
    ['NotAllowedError', 'The camera is blocked'],
    ['SecurityError', 'The camera is blocked'],
    ['NotReadableError', 'The camera did not start'],
  ])('%s shows "%s" with Try again and From file…', async (name, title) => {
    const camera = fakeCamera();
    camera.failWith = name;
    await openDialog(camera);
    expect(dlg().querySelector('.dk-ph-problem')?.textContent).toContain(title);
    expect(dlg().querySelector('video')).toBeNull();
    expect(button('From file…')).not.toBeNull();
    camera.failWith = null;
    await click(button('Try again'));
    expect(dlg().querySelector('video')).not.toBeNull();
    expect(dlg().querySelector('.dk-ph-problem')).toBeNull();
  });

  const pick = async (file: File): Promise<void> => {
    const input = q<HTMLInputElement>('input[type=file]');
    expect(input.accept).toBe('image/jpeg,image/png');
    Object.defineProperty(input, 'files', { configurable: true, value: [file] });
    await act(() => {
      input.dispatchEvent(new Event('change', { bubbles: true }));
    });
    await settle();
  };

  it('From file… works when there is no camera', async () => {
    const camera = fakeCamera();
    camera.failWith = 'NotFoundError';
    const { used } = await openDialog(camera);
    await pick(new File([new Uint8Array(100)], 'me.png', { type: 'image/png' }));
    expect(dlg().querySelector('.dk-ph-thumb')).not.toBeNull();
    await click(button('Use photo'));
    expect(used).toHaveLength(1);
  });

  it('refuses a non-image file and a 20 MB file with a message', async () => {
    const { used } = await openDialog();
    await pick(new File(['<html>'], 'evil.png', { type: 'text/html' }));
    expect(dlg().querySelector('[role=alert]')?.textContent).toContain('not a JPEG or PNG');
    const big = new File([new Uint8Array(1)], 'big.jpg', { type: 'image/jpeg' });
    Object.defineProperty(big, 'size', { value: 20 * 1024 * 1024 });
    await pick(big);
    expect(dlg().querySelector('[role=alert]')?.textContent).toContain('bigger than 10 MB');
    expect(dlg().querySelector('.dk-ph-thumb')).toBeNull();
    expect(used).toHaveLength(0);
  });

  it('works in Arabic (right to left) with the Arabic note', async () => {
    videoSize();
    await show(<PhotoDialog camera={fakeCamera()} name="منى" barcode="A00000002" codec={codecFor()} onUse={() => Promise.resolve()} onCancel={() => undefined} />, 'ar');
    expect(dlg().textContent).toContain('صورة العضو');
    expect(dlg().textContent).toContain('الصورة بتتحفظ على الجهاز ده');
  });
});

// ---- avatars and the URL cache ----------------------------------------------------------------

const ID = (n: number): string => `0190a1b2-c3d4-7e5f-8a9b-${n.toString(16).padStart(12, '0')}`;

describe('photo URLs', () => {
  it('shows the photo, or the initial when there is none or it is not on this PC', async () => {
    const photos = fakePhotos();
    await photos.save(ID(1), JPEG());
    await show(
      <PhotosContext.Provider value={{ photos, tick: 0 }}>
        <PhotoAvatar photoId={ID(1)} name="Mona" className="dk-ini big" />
        <PhotoAvatar photoId={ID(2)} name="Sara" className="dk-ini big" />
        <PhotoAvatar photoId={null} name="Nour" className="dk-ini big" />
      </PhotosContext.Provider>,
    );
    expect(root().querySelectorAll('img.dk-photo')).toHaveLength(1);
    expect(root().querySelector('img.dk-photo')?.getAttribute('src')).toMatch(/^blob:/);
    expect([...root().querySelectorAll('div.dk-ini')].map((d) => d.textContent)).toEqual(['S', 'N']);
  });

  it('reads a photo once for many avatars and asks again after new photos arrive', async () => {
    const photos = fakePhotos();
    const view = (tick: number) => (
      <PhotosContext.Provider value={{ photos, tick }}>
        <PhotoAvatar photoId={ID(1)} name="Mona" className="dk-ini" />
        <PhotoAvatar photoId={ID(1)} name="Mona" className="dk-ini" />
      </PhotosContext.Provider>
    );
    await show(view(0));
    expect(root().querySelectorAll('img')).toHaveLength(0);
    await photos.save(ID(1), JPEG());
    await show(view(1));
    expect(root().querySelectorAll('img')).toHaveLength(2);
    // eslint-disable-next-line @typescript-eslint/unbound-method
    expect(URL.createObjectURL).toHaveBeenCalledTimes(1);
  });

  it('keeps at most 200 URLs and revokes the least recent ones that nothing shows', async () => {
    const photos = fakePhotos();
    function One({ n }: { readonly n: number }) {
      return <span>{usePhotoUrl(ID(n)) === null ? 'wait' : 'ok'}</span>;
    }
    for (let n = 1; n <= PHOTO_CACHE_MAX + 5; n++) await photos.save(ID(n), JPEG(n % 200));
    for (let n = 1; n <= PHOTO_CACHE_MAX + 5; n++) {
      await show(
        <PhotosContext.Provider value={{ photos, tick: 0 }}>
          <One n={n} />
        </PhotosContext.Provider>,
      );
    }
    expect(photoCacheSize()).toBeLessThanOrEqual(PHOTO_CACHE_MAX);
    expect(revoked.length).toBeGreaterThanOrEqual(5);
  });

  it('never evicts a photo that is on screen', async () => {
    const photos = fakePhotos();
    for (let n = 1; n <= PHOTO_CACHE_MAX + 20; n++) await photos.save(ID(n), JPEG(n % 200));
    function Many() {
      return (
        <>
          {Array.from({ length: PHOTO_CACHE_MAX + 20 }, (_, i) => (
            <PhotoAvatar key={i} photoId={ID(i + 1)} name="x" className="dk-ini sm" />
          ))}
        </>
      );
    }
    await show(
      <PhotosContext.Provider value={{ photos, tick: 0 }}>
        <Many />
      </PhotosContext.Provider>,
    );
    expect(root().querySelectorAll('img')).toHaveLength(PHOTO_CACHE_MAX + 20);
    expect(revoked).toHaveLength(0);
  });
});

// ---- the screens ------------------------------------------------------------------------------

async function toMembers(rig: Rig, lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn('Owner', OWNER_PIN);
  await click(button(lang === 'ar' ? 'الأعضاء' : 'Members'));
}

/** jsdom has no canvas: a stand-in that "encodes" 25 KB. */
function stubCanvas(): void {
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue({ drawImage: () => undefined } as unknown as CanvasRenderingContext2D);
  vi.spyOn(HTMLCanvasElement.prototype, 'toBlob').mockImplementation((callback) => {
    callback(new Blob([new Uint8Array([0xff, 0xd8, 0xff, ...new Array<number>(25 * KB).fill(1)])], { type: 'image/jpeg' }));
  });
}

const ownerActor = { staff: { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true } };

const customerRow = async (rig: Rig, name: string) => (await rig.store.read<{ id: string; photo_id: string | null }>('SELECT id, photo_id FROM customers WHERE name = ?', [name]))[0];

describe('the member panel', () => {
  it('takes a photo: the file, the queue and the row are written, and the avatar shows it', async () => {
    videoSize();
    stubCanvas();
    const rig = await makeRig();
    await addMember(rig, 'Mona Ali');
    await toMembers(rig);
    expect(root().querySelector('.dk-panel .dk-ini.huge')?.textContent).toBe('M');
    expect(root().textContent).not.toContain('Remove photo');
    await click(button('Photo'));
    await click(button('Take'));
    await click(button('Use photo'));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    const row = await customerRow(rig, 'Mona Ali');
    expect(row?.photo_id).not.toBeNull();
    expect([...rig.photos.files.keys()]).toEqual([row?.photo_id]);
    expect(await rig.store.photoQueueCount()).toBe(1);
    expect(rig.camera.stopped).toBe(rig.camera.tracks);
    expect(q('.dk-panel img.dk-photo.huge').getAttribute('src')).toMatch(/^blob:/);
    expect(text()).toContain('Photo saved.');
    // The list row shows a small one too.
    expect(root().querySelectorAll('.dk-table img.dk-photo')).toHaveLength(1);
    expect(button('Remove photo')).not.toBeNull();
  });

  it('removes the photo after a confirmation', async () => {
    const rig = await makeRig();
    const { id } = await addMember(rig, 'Mona Ali');
    await setMemberPhoto(ctxFor(rig), rig.photos, ownerActor, id, JPEG());
    await toMembers(rig);
    expect(root().querySelector('.dk-panel img.dk-photo')).not.toBeNull();
    await click(button('Remove photo'));
    expect(q('[role=dialog]').textContent).toContain('Remove the photo?');
    await click(button('Cancel'));
    expect((await customerRow(rig, 'Mona Ali'))?.photo_id).not.toBeNull();
    await click(button('Remove photo'));
    await act(() => {
      q<HTMLFormElement>('[role=dialog] form').requestSubmit();
    });
    await settle();
    expect((await customerRow(rig, 'Mona Ali'))?.photo_id).toBeNull();
    expect(rig.photos.files.size).toBe(0);
    expect(await rig.store.photoQueueCount()).toBe(0);
    expect(root().querySelector('.dk-panel img.dk-photo')).toBeNull();
    expect(root().querySelector('.dk-panel .dk-ini.huge')?.textContent).toBe('M');
  });

  it('is off when the desk is read-only, and deleting the member deletes the local photo', async () => {
    const rig = await makeRig();
    const { id } = await addMember(rig, 'Mona Ali');
    const photo = await setMemberPhoto(ctxFor(rig), rig.photos, ownerActor, id, JPEG());
    await rig.store.setMetaMany({ license: 'none', paired_at: String(Date.now() - 30 * 86_400_000) });
    await toMembers(rig);
    expect(button('Photo').disabled).toBe(true);
    expect(button('Remove photo').disabled).toBe(true);
    // Back to normal: delete the member.
    await rig.store.setMetaMany({ license: 'perpetual' });
    await anonymizeMember(ctxFor(rig), rig.photos, ownerActor, id);
    expect(rig.photos.files.has(photo)).toBe(false);
  });
});

describe('check-in and the card sheet', () => {
  it('the check-in result card shows the photo of who walked in', async () => {
    const rig = await makeRig();
    const { id, barcode } = await addMember(rig, 'Mona Ali', { start: 0, pay: 50_000 });
    await setMemberPhoto(ctxFor(rig), rig.photos, ownerActor, id, JPEG());
    await show(<DeskApp deps={rig.deps} />, 'en');
    await signIn('Owner', OWNER_PIN);
    await click(button('Check-in'));
    const input = q<HTMLInputElement>('input[data-scan]');
    await act(() => {
      input.value = barcode;
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
    await act(() => {
      input.form?.requestSubmit();
    });
    await settle();
    expect(root().querySelector('.dk-result img.dk-photo.big')).not.toBeNull();
  });

  it('the card sheet carries the photo when it has one', async () => {
    await show(<CardSheet gymName="Iron" date="2026-12-10" cards={[{ name: 'Mona', barcode: 'A00000001', photoUrl: 'blob:fake/9' }, { name: 'Sara', barcode: 'A00000002' }]} />);
    const photos = [...root().querySelectorAll('.dk-mcard-photo')];
    expect(photos[0]?.querySelector('img')?.getAttribute('src')).toBe('blob:fake/9');
    expect(photos[1]?.querySelector('img')).toBeNull();
    expect(photos[1]?.textContent).toBe('S');
  });
});

describe('the Backup page', () => {
  async function backupPage(rig: Rig, lang: 'en' | 'ar' = 'en'): Promise<void> {
    await show(<DeskApp deps={rig.deps} />, lang);
    await signIn('Owner', OWNER_PIN);
    await click(button(lang === 'en' ? 'Backup' : 'النسخ الاحتياطي'));
  }

  it('says how many photos wait for the internet, and nothing when none do', async () => {
    const rig = await makeRig();
    await backupPage(rig);
    expect(text()).not.toContain('waiting for the internet');
    await rig.store.queuePhoto(ID(1));
    await rig.deps.syncer.refresh();
    await settle();
    expect(q('[data-testid=dk-photos-waiting]').textContent).toBe('1 photo waiting for the internet. It is sent by itself when it is back.');
    await rig.store.queuePhoto(ID(2));
    await rig.deps.syncer.refresh();
    await settle();
    expect(q('[data-testid=dk-photos-waiting]').textContent).toBe('2 photos waiting for the internet. They are sent by themselves when it is back.');
    await rig.store.unqueuePhoto(ID(1));
    await rig.store.unqueuePhoto(ID(2));
    await rig.deps.syncer.refresh();
    await settle();
    expect(root().querySelector('[data-testid=dk-photos-waiting]')).toBeNull();
  });

  it('has an Arabic line', async () => {
    const rig = await makeRig();
    await rig.store.queuePhoto(ID(1));
    await backupPage(rig, 'ar');
    await rig.deps.syncer.refresh();
    await settle();
    expect(q('[data-testid=dk-photos-waiting]').textContent).toContain('مستنية النت');
  });
});
