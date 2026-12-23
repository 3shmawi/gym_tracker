// Exercise media (D2): what the dashboard reads and writes for a gym.
// Tables: exercise_images (0013, public read), gym_exercise_images (0015),
// gym_exercise_videos (0017), gym_exercise_steps (0029). docs/features/dashboard.md → "D2 Exercise media".

export type Muscle = 'chest' | 'back' | 'shoulders' | 'arms' | 'legs' | 'core' | 'cardio';

/** One exercise of the app's library (src/exercises/library.ts). */
export interface LibraryExercise {
  /** snake_case library id, as stored in gym_exercise_images.exercise_id. */
  readonly id: string;
  readonly en: string;
  readonly ar: string;
  readonly muscle: Muscle;
  /** The library has its own how-to video (members see it when the gym has none). */
  readonly libraryVideo: boolean;
  /** Starting targets when it is added to a plan (the app's catalog). */
  readonly sets: number;
  readonly reps: number;
  /** Seconds. */
  readonly rest: number;
  /** Weight step, kg. */
  readonly step: number;
  /** The app's default unit for it. */
  readonly unit: 'kg' | 'plate' | 'reps' | 'seconds' | 'cardio';
  /** Cardio targets: seconds, metres, and whether the distance is typed in metres. */
  readonly secs?: number;
  readonly meters?: number;
  readonly inMeters?: boolean;
  /** The app's built-in how-to steps (2-3), shown when the gym wrote none. */
  readonly steps: readonly ExerciseStep[];
}

/** One how-to step, in both languages; '' = not written (at least one is). */
export interface ExerciseStep {
  readonly ar: string;
  readonly en: string;
}

/** What the Exercises tab and page need of any exercise, the library's or one a captain wrote into a plan. */
export interface ExerciseLike {
  readonly id: string;
  readonly en: string;
  readonly ar: string;
  /** null for an exercise written into a plan: it has no muscle group. */
  readonly muscle: Muscle | null;
  readonly libraryVideo: boolean;
  /** Written in a member's plan, not part of the app's library. */
  readonly custom: boolean;
  /** Written by the gym in a section of its own (gx_…, migration 0032). */
  readonly gym?: boolean;
}

/** A gym's own video for an exercise: the id only, never a URL. */
export interface VideoRef {
  readonly id: string;
  readonly start: number | null;
  readonly end: number | null;
}

/** A picture of the shared library, as the picker shows it. */
export interface CatalogPicture {
  /** exercises/ek-0055-tension */
  readonly publicId: string;
  /** ek-0055: the two frames of one move share it. */
  readonly exerciseKey: string;
  /** tension = start of the move, relaxation = end. */
  readonly frame: 'tension' | 'relaxation';
  readonly title: string;
}

/** Everything a gym chose: picture ids in order (cover first) and the video, per exercise id. */
export interface GymMedia {
  readonly pictures: ReadonlyMap<string, readonly string[]>;
  readonly videos: ReadonlyMap<string, VideoRef>;
  /** Exercise ids the gym wrote steps for (the steps are read on the exercise page). */
  readonly steps: ReadonlySet<string>;
}

/** A picture on the gym's shelf (an upload): what list_gym_pictures answers, checked. */
export interface ShelfPicture {
  readonly id: string;
  /** `gym-pictures/<id>`. */
  readonly publicId: string;
  readonly width: number;
  readonly height: number;
  readonly bytes: number;
  readonly createdAt: Date | null;
  /** How many exercises of the gym show it. */
  readonly usedBy: number;
}

/** What the upload function answers when it stored a picture. */
export interface UploadedPicture {
  readonly id: string;
  readonly publicId: string;
  readonly width: number;
  readonly height: number;
}
