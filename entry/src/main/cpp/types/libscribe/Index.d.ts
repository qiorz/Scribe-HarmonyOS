export interface AudioTrack { index: number; language: string; title: string; codec: string; durationMs: number; }
export interface FileInfo { fingerprint: string; tracks: AudioTrack[]; }
export interface TimedWord { startMs: number; endMs: number; text: string; }
export interface Cue extends TimedWord { coarse: boolean; words?: TimedWord[]; }
export interface Chunk { nextMs: number; eof: boolean; cues: Cue[]; englishFallback?: boolean; }
export const probe: () => string;
export const models: (root: string) => string[];
export const install: (fd: number, offset: number, length: number, root: string) => Promise<string>;
export const inspectFile: (fd: number) => Promise<FileInfo>;
export const cacheAudio: (fd: number, track: number, path: string) => Promise<void>;
export const recognize: (fd: number, track: number, fromMs: number, root: string, model: string, language: string, threads: number) => Promise<Chunk>;
export const preview: (fd: number, track: number, startMs: number, endMs: number) => Promise<ArrayBuffer>;
export const release: () => Promise<string>;
export const testAccel: () => Promise<string>;
