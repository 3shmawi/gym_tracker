// In-memory stand-ins for the Rust photo commands (`src-tauri/src/photo.rs`, same
// id and JPEG rules) and for the camera.
import type { PhotoCommands } from '../../src/desksync/photos';
import type { CameraApi, CameraInfo } from '../../src/desk/photoCapture';

const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export interface FakePhotos extends PhotoCommands {
  files: Map<string, Uint8Array>;
  /** Every id passed to `read`, in order. */
  reads: string[];
  failSave: boolean;
  failRemove: boolean;
}

export const JPEG = (extra = 0): Uint8Array => new Uint8Array([0xff, 0xd8, 0xff, 0xe0, extra, 1, 2, 3]);

export function fakePhotos(): FakePhotos {
  const files = new Map<string, Uint8Array>();
  const state = { failSave: false, failRemove: false };
  const reads: string[] = [];
  return {
    files,
    reads,
    get failSave() {
      return state.failSave;
    },
    set failSave(value: boolean) {
      state.failSave = value;
    },
    get failRemove() {
      return state.failRemove;
    },
    set failRemove(value: boolean) {
      state.failRemove = value;
    },
    save: (id, bytes) => {
      if (!ID.test(id)) return Promise.reject(new Error('bad_id'));
      if (bytes.length === 0 || bytes.length > 200_000 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) return Promise.reject(new Error('bad_photo'));
      if (state.failSave) return Promise.reject(new Error('io'));
      files.set(id, bytes);
      return Promise.resolve();
    },
    read: (id) => {
      reads.push(id);
      // Like Tauri: an `Err(String)` rejects with the string itself.
      // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
      if (!ID.test(id)) return Promise.reject('bad_id');
      const found = files.get(id);
      // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
      return found === undefined ? Promise.reject('not_found') : Promise.resolve(found);
    },
    remove: (id) => {
      if (state.failRemove) return Promise.reject(new Error('io'));
      files.delete(id);
      return Promise.resolve();
    },
    list: () => Promise.resolve([...files.keys()].sort()),
  };
}

export interface FakeCamera extends CameraApi {
  opened: (string | null)[];
  /** Tracks stopped so far. */
  stopped: number;
  /** Tracks handed out so far. */
  tracks: number;
  /** Make the next `open` fail with a DOMException-like error of this name. */
  failWith: string | null;
}

export function fakeCamera(cameras: CameraInfo[] = [{ deviceId: 'cam-1', label: 'Front camera' }]): FakeCamera {
  const camera: FakeCamera = {
    opened: [],
    stopped: 0,
    tracks: 0,
    failWith: null,
    open: (deviceId) => {
      camera.opened.push(deviceId);
      if (camera.failWith !== null) return Promise.reject(Object.assign(new Error('camera'), { name: camera.failWith }));
      camera.tracks += 1;
      const track = {
        stop: () => {
          camera.stopped += 1;
        },
        getSettings: () => ({ deviceId: deviceId ?? cameras[0]?.deviceId }),
      };
      return Promise.resolve({ getTracks: () => [track], getVideoTracks: () => [track] } as unknown as MediaStream);
    },
    devices: () => Promise.resolve(cameras),
  };
  return camera;
}
