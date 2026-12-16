import type { Clip, Frame } from "./DevinPortrait";
import camera from "../../mascot-fixtures/memocard-devin-v3-camera.webp";
import coffee from "../../mascot-fixtures/memocard-devin-v3-coffee.webp";
import glasses from "../../mascot-fixtures/memocard-devin-v3-glasses.webp";
import mood from "../../mascot-fixtures/memocard-devin-v3-mood.webp";
import signs from "../../mascot-fixtures/memocard-devin-v3-signs.webp";
import lift from "../../mascot-fixtures/memocard-devin-v3-lift.webp";
import social from "../../mascot-fixtures/memocard-devin-v3-social.webp";
import nap from "../../mascot-fixtures/memocard-devin-v3-nap.webp";
import gaze from "../../mascot-fixtures/memocard-devin-v3-gaze.webp";

// Ease an open smile down to closed lips before the eyes return to the pointer.
const softenSmile: Frame[] = [[8, 165, undefined, glasses], [0, 130, undefined, glasses]];

const photo: Clip = { sheet: camera, peak: 6, frames: [
  [1, 55], [2, 55], [3, 55], [4, 55], [5, 60], [6, 100], [7, 330, "flash"],
  [5, 65], [4, 75], [8, 165], [0, 140],
] };
const sip: Clip = { sheet: coffee, peak: 3, frames: [
  [2, 65], [3, 70], [4, 55], [5, 550, "notes"], [4, 60], [7, 90], [8, 95],
  [0, 115, undefined, lift],
] };
const push: Clip = { sheet: glasses, peak: 4, frames: [
  [1, 70], [2, 75], [3, 75], [4, 70], [5, 340, "glint"], [6, 75],
  [7, 80], [2, 70], ...softenSmile,
] };
const idea: Clip = { sheet: mood, peak: 4, frames: [
  [2, 90, undefined, gaze], [3, 360, "question"], [0, 90], [4, 90], [5, 490, "bulb"],
  ...softenSmile,
] };
const peace: Clip = { sheet: signs, peak: 5, frames: [
  [0, 65, undefined, lift], [3, 65, undefined, lift], [4, 75, undefined, lift], [1, 85],
  [5, 60, undefined, lift], [2, 440, "sparkles"], [5, 85, undefined, lift], [1, 85],
  [4, 75, undefined, lift], [3, 90, undefined, lift], [0, 120, undefined, lift],
] };
const heart: Clip = { sheet: signs, peak: 4, frames: [
  [0, 75, undefined, lift], [6, 75, undefined, lift], [3, 85], [4, 90],
  [5, 530, "hearts"], [4, 90], [3, 80], [6, 90, undefined, lift], [0, 125, undefined, lift],
] };
const sleep: Clip = { sheet: nap, peak: 7, frames: [
  [0, 170], [1, 110], [2, 330], [1, 85], [0, 90], [3, 130], [4, 170], [5, 1000, "sleep"],
  [6, 140], [7, 200], [8, 270], [0, 165, undefined, camera],
] };
const hello: Clip = { sheet: social, peak: 3, frames: [
  [0, 70, undefined, lift], [0, 95], [1, 135], [2, 230, "sparkles"],
  [1, 120], [2, 170], [1, 110], [0, 100], [0, 125, undefined, lift],
] };
const laugh: Clip = { sheet: social, peak: 3, frames: [
  [8, 90, undefined, glasses], [3, 110], [4, 100], [5, 340, "laugh"],
  [4, 100], [5, 170], [4, 105], [3, 135], ...softenSmile,
] };
const think: Clip = { sheet: social, peak: 3, frames: [
  [0, 75, undefined, lift], [6, 90], [7, 155], [8, 680, "ellipsis"],
  [7, 145], [6, 120], [0, 150, undefined, lift],
] };
const shy: Clip = { sheet: signs, peak: 4, frames: [
  [0, 90, undefined, lift], [1, 125, undefined, lift], [7, 140], [8, 90, undefined, lift],
  [8, 520, "hearts"], [8, 95, undefined, lift], [7, 125], [1, 115, undefined, lift], [0, 145, undefined, lift],
] };
const surprise: Clip = { sheet: mood, peak: 1, frames: [
  [0, 110], [1, 350, "surprise"], [2, 370], [5, 145], ...softenSmile,
] };
export const breath: Clip = { sheet: mood, peak: 0, frames: [[6, 540], [7, 650], [8, 410], [7, 280]] };
export const actions = { photo, sip, push, idea, peace, heart, sleep, hello, laugh, think, shy, surprise };
export const rests = [sip, push, think, shy, sleep, idea];
