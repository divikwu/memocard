import face from "../../mascot-fixtures/memocard-devin-studio-portrait-reactions.webp";
import props from "../../mascot-fixtures/memocard-devin-studio-portrait-props.webp";
import lift from "../../mascot-fixtures/memocard-devin-studio-portrait-lift.webp";
import signs from "../../mascot-fixtures/memocard-devin-studio-portrait-signs.webp";
import social from "../../mascot-fixtures/memocard-devin-studio-portrait-social.webp";
import motion from "../../mascot-fixtures/memocard-devin-studio-portrait-motion.webp";
import beats from "../../mascot-fixtures/memocard-devin-studio-portrait-beats.webp";
import body from "../../mascot-fixtures/memocard-devin-studio-reactions.webp";
import leisure from "../../mascot-fixtures/memocard-devin-studio-leisure.webp";
import travel from "../../mascot-fixtures/memocard-devin-studio-travel.webp";
import active from "../../mascot-fixtures/memocard-devin-studio-social.webp";
import depart from "../../mascot-fixtures/memocard-devin-studio-depart.webp";
import sketch from "../../mascot-fixtures/memocard-devin-studio-sketch.webp";
import pauses from "../../mascot-fixtures/memocard-devin-studio-beats.webp";
import outing from "../../mascot-fixtures/memocard-devin-studio-outing.webp";
import greet from "../../mascot-fixtures/memocard-devin-studio-greet.webp";
import type { Clip, Frame } from "./DevinPortrait";

// Each row has three painted poses. Play the approach backwards to put a prop away.
function gesture(sheet: string, approach: Frame[], hold: Frame): Clip {
  return { sheet, peak: approach.length, lowerOnInterrupt: true, frames: [
    ...approach, hold, ...approach.slice().reverse(),
  ] };
}

const photo = gesture(props, [[0, 100, undefined, lift], [0, 75], [1, 75], [2, 80, undefined, lift]], [2, 355, "flash"]);
const sip = gesture(props, [[3, 85, undefined, lift], [3, 90], [4, 90], [5, 80, undefined, lift]], [5, 540, "notes"]);
const glasses = gesture(props, [[6, 90], [7, 80, undefined, lift], [7, 90]], [8, 340, "glint"]);
const idea: Clip = { sheet: face, peak: 2, frames: [[0, 410, "question"], [1, 140], [2, 560, "bulb"], [5, 110]] };
const peace = gesture(signs, [[0, 115, undefined, motion], [0, 85], [1, 145]], [2, 485, "sparkles"]);
const heart = gesture(signs, [[3, 125], [4, 170]], [5, 570, "hearts"]);
const nap: Clip = { sheet: face, peak: 6, frames: [
  [3, 210, undefined, beats], [6, 120, undefined, motion], [4, 365, undefined, beats], [6, 120, undefined, motion],
  [3, 175, undefined, beats], [5, 180, undefined, beats],
  [7, 1050, "sleep"], [5, 160, undefined, beats], [8, 350, "question"], [5, 150],
] };
const wave: Clip = { sheet: social, peak: 2, lowerOnInterrupt: true, frames: [
  [0, 130, undefined, motion], [1, 130, undefined, motion], [2, 235, "wave"], [1, 145], [2, 180],
  [1, 110, undefined, motion], [0, 110, undefined, motion],
] };
const laugh: Clip = { sheet: social, peak: 2, frames: [
  [3, 135], [4, 135], [5, 350, "laugh"], [4, 115], [5, 160], [4, 135], [3, 160],
] };
const think = gesture(social, [[6, 130], [7, 240]], [8, 690, "ellipsis"]);
const shy = gesture(signs, [[6, 190], [7, 180]], [8, 560, "hearts"]);
const surprise: Clip = { sheet: beats, peak: 1, frames: [[0, 140], [1, 420, "surprise"], [2, 520, "sparkles"]] };
const breath: Clip = { sheet: beats, peak: 1, frames: [[7, 360], [6, 420], [7, 160], [8, 370]] };

export const studioPortrait = {
  clicks: [photo, sip, glasses, idea, peace, heart, nap, wave, laugh, think, shy, surprise],
  rests: [breath, sip, think, shy, nap, idea],
  preload: [props, lift, signs, social, motion, beats],
};

const shutter: Clip = { sheet: body, peak: 3, lowerOnInterrupt: true, frames: [
  [0, 110], [1, 95], [2, 90], [6, 415, "flash"], [2, 100], [7, 160], [0, 110],
] };
const coffee = gesture(leisure, [[0, 130], [1, 115, undefined, outing], [1, 120], [2, 100, undefined, outing]], [2, 630, "notes"]);
const watch = gesture(leisure, [[3, 155], [4, 250]], [5, 470, "glint"]);
const gym: Clip = { sheet: depart, peak: 5, frames: [
  [3, 150, undefined, leisure], [4, 310, "glint", leisure], [5, 160, undefined, leisure],
  [3, 170], [4, 220], [5, 585, "sparkles"], [4, 180], [3, 170],
] };
const map: Clip = { sheet: travel, peak: 5, lowerOnInterrupt: true, frames: [
  [0, 135, undefined, pauses], [0, 180], [1, 425, "question"], [1, 200, undefined, pauses],
  [2, 140, undefined, pauses], [2, 560, "bulb"], [1, 175], [0, 150], [0, 110, undefined, pauses],
] };
const draw: Clip = { sheet: sketch, peak: 7, lowerOnInterrupt: true, frames: [
  [0, 120], [1, 140], [2, 160], [3, 395, "bulb"], [4, 270], [5, 200],
  [6, 170], [7, 690, "sparkles"], [6, 150], [8, 165], [0, 135],
] };
const love = gesture(leisure, [[6, 135], [7, 180]], [8, 550, "hearts"]);
const sleep: Clip = { sheet: travel, peak: 3, frames: [
  [3, 160, undefined, pauses], [6, 365], [5, 190, undefined, pauses], [7, 990, "sleep"],
  [5, 130, undefined, pauses], [8, 430, "surprise"],
] };
const hello: Clip = { sheet: greet, peak: 2, lowerOnInterrupt: true, frames: [
  [0, 120], [1, 165], [2, 260, "wave"], [1, 140], [2, 160], [1, 145], [0, 115],
] };
const music: Clip = { sheet: active, peak: 3, lowerOnInterrupt: true, frames: [
  [3, 135], [6, 135, undefined, pauses], [4, 160], [5, 460, "notes"],
  [7, 230, undefined, pauses], [8, 270, "notes", pauses], [5, 180], [4, 155], [3, 145],
] };
const review: Clip = { sheet: depart, peak: 3, lowerOnInterrupt: true, frames: [
  [6, 145], [7, 290], [8, 380, undefined, body], [8, 490, "sparkles"], [7, 135], [6, 120],
] };
const walk: Clip = { sheet: depart, peak: 2, frames: [
  [0, 135], [6, 215, undefined, outing], [7, 310, "speed", outing],
  [8, 230, undefined, outing], [6, 155, undefined, outing], [0, 115],
] };
const stretch = gesture(greet, [[3, 195], [4, 265]], [5, 680, "breathe"]);
const look: Clip = { sheet: greet, peak: 1, frames: [[8, 400], [7, 460], [8, 210]] };

export const studioBody = {
  clicks: [shutter, coffee, gym, map, draw, love, sleep, hello, music, review, walk, stretch],
  rests: [watch, look, review, stretch, shutter, sleep],
  preload: [greet, leisure, travel, active, depart, sketch, pauses, outing],
};
