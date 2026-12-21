import { describe, expect, it } from 'vitest';
import { addAll, addPicture, isPictureId, pictureUrl, SHELF_ID, togglePicture } from '../src/exercises/pictures';

const UUID = '0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f';
const shelf = (id = UUID) => `gym-pictures/${id}`;
const lib = 'exercises/ek-0055-tension';

describe('shelf picture ids', () => {
  it('accepts a lower-case uuid under gym-pictures/, and library ids', () => {
    expect(SHELF_ID.test(shelf())).toBe(true);
    expect(isPictureId(shelf())).toBe(true);
    expect(isPictureId(lib)).toBe(true);
  });

  it.each([
    'gym-pictures/../x',
    'gym-pictures/..%2fx',
    'GYM-PICTURES/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f',
    'gym-pictures/0B8C2F3E-5D1A-4C7B-9E60-1A2B3C4D5E6F',
    'gym-pictures/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6',
    'gym-pictures/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6fa',
    'gym-pictures/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f\n',
    ' gym-pictures/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f',
    'gym-pictures/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f.png',
    'gym-pictures/',
    'gym-pictures/x/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f',
    'https://res.cloudinary.com/azm/image/upload/gym-pictures/0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f',
    'javascript:alert(1)',
    '',
  ])('refuses %j', (bad) => {
    expect(isPictureId(bad)).toBe(false);
    expect(pictureUrl('azm-media', bad, 'thumb')).toBeNull();
    expect(addPicture([], bad)).toEqual([]);
  });

  it('refuses things that are not strings', () => {
    for (const v of [null, undefined, 42, {}, [shelf()]]) expect(isPictureId(v)).toBe(false);
  });
});

describe('shelf picture URLs', () => {
  it('have no extension, fixed transformations and the two widths', () => {
    expect(pictureUrl('azm-media', shelf(), 'thumb')).toBe(`https://res.cloudinary.com/azm-media/image/upload/c_limit,w_160,f_webp,q_auto/gym-pictures/${UUID}`);
    expect(pictureUrl('azm-media', shelf(), 'large')).toBe(`https://res.cloudinary.com/azm-media/image/upload/c_limit,w_640,f_webp,q_auto/gym-pictures/${UUID}`);
    // Library ids keep their .png.
    expect(pictureUrl('azm-media', lib, 'thumb')).toBe('https://res.cloudinary.com/azm-media/image/upload/c_limit,w_160,f_webp,q_auto/exercises/ek-0055-tension.png');
    expect(pictureUrl(null, shelf(), 'thumb')).toBeNull();
    expect(pictureUrl('Bad/Cloud', shelf(), 'thumb')).toBeNull();
  });
});

describe('lists with both kinds', () => {
  it('add, toggle and addAll take shelf ids; at most 6 in all', () => {
    const other = shelf('11111111-2222-4333-8444-555555555555');
    let list: readonly string[] = [];
    list = addPicture(list, shelf());
    list = addPicture(list, lib);
    expect(list).toEqual([shelf(), lib]);
    expect(addPicture(list, shelf())).toBe(list);
    expect(togglePicture(list, shelf())).toEqual([lib]);
    expect(togglePicture(list, other)).toEqual([shelf(), lib, other]);
    const many = addAll([], [1, 2, 3, 4, 5, 6, 7].map((n) => `gym-pictures/00000000-0000-4000-8000-00000000000${n}`));
    expect(many).toHaveLength(6);
  });
});
