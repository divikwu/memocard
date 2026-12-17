import type { ComponentProps } from "react";
import type { EmoteMark } from "./Zhixing";

export type Mark = ComponentProps<typeof EmoteMark>["name"];
export type Pose = [sheet: string, cell: number, ms: number, mark?: Mark];
export type Sequence = { name: string; frames: Pose[]; peak: number };

function clip(name: string, sheet: string, ...steps: (Pose | [number, number, Mark?])[]): Sequence {
  const frames = steps.map<Pose>(step => {
    if (typeof step[0] === "string") return step as Pose;
    const [cell, ms, mark] = step as [number, number, Mark?];
    return [sheet, cell, ms, mark];
  });
  return sequenceFromFrames(name, frames);
}

function sequenceFromFrames(name: string, frames: Pose[]): Sequence {
  // Reduced motion shows the main expression, never the preceding question.
  const peak = frames.reduce((last, frame, i) => frame[3] ? i : last, 0);
  return { name, frames, peak };
}

const reach: Pose = ["sample", 1, 95];
const lift: Pose = ["sample", 2, 110];
const lower: Pose = ["sample", 2, 120];
const pocket: Pose = ["sample", 1, 105];
const smile: Pose = ["sample", 6, 160];
const rest: Pose = ["sample", 0, 130];

export const bodyActions = [
  clip("photo", "photo",
    [1, 110], [2, 125], [3, 120], [4, 120], [5, 200], [6, 350, "flash"],
    [5, 95], [4, 105], [7, 330], [8, 290], ["review", 7, 165], [2, 100], [1, 120], [0, 160]),
  clip("sip", "coffee",
    reach, [0, 110], [1, 120], [2, 115], [3, 110], [4, 115], [5, 175], [6, 510, "notes"],
    [7, 180], [8, 230], [2, 125], [1, 120], [0, 110], pocket),
  clip("push", "sample",
    reach, lift, [3, 100], [4, 120], [5, 410, "glint"], [4, 115], [3, 100], lower, pocket, rest),
  clip("idea", "ideas",
    reach, lift, [0, 100], [1, 110], [3, 370, "question"], [1, 90], [4, 135],
    [5, 490, "bulb"], ["sample", 3, 105], lower, pocket, smile, rest),
  clip("peace", "signs",
    reach, lift, [0, 130], [1, 190], [2, 430, "sparkles"], [1, 155], [0, 120], lower, pocket, rest),
  clip("heart", "signs",
    reach, lift, [3, 140], [4, 170], [5, 480, "hearts"], [4, 155], [3, 115], lower, pocket, rest),
  clip("sleep", "sleep",
    [0, 230], reach, lift, [1, 140], [2, 440], [1, 145], [3, 240], [1, 120], [4, 220],
    [5, 280], [6, 950, "sleep"], [5, 115], [7, 185], [8, 290], rest),
  clip("hello", "social",
    reach, lift, [0, 145], [1, 180], [2, 280, "sparkles"], [1, 155], [2, 175], [1, 145],
    [0, 115], lower, pocket, smile, rest),
  clip("laugh", "sample",
    [0, 90], smile, [7, 150], [8, 390, "laugh"], [7, 155], [8, 180], [7, 150], [6, 225], [0, 160]),
  clip("think", "ideas",
    reach, lift, [0, 140], [1, 195], [2, 830, "ellipsis"], [1, 195], [0, 145], lower, pocket, rest),
  clip("shy", "signs",
    [6, 230], reach, lift, [7, 185], [8, 600, "hearts"], [7, 135], lower, pocket, [6, 270], rest),
  clip("surprise", "ideas",
    reach, [6, 155], [7, 380, "surprise"], [8, 350], pocket, smile, rest),
  clip("review", "review",
    ["photo", 1, 125], [3, 145], [4, 180], [5, 350], [6, 405, "sparkles"],
    [5, 135], [4, 135], [7, 200], [8, 145], pocket, rest),
  clip("strap", "review",
    reach, lift, [0, 145], [1, 170], [2, 350, "rays"], [1, 160], [0, 125], lower, pocket, rest),
  clip("watch", "social",
    reach, [3, 180], [4, 425], [5, 325, "surprise"], [4, 150], [3, 135], pocket, rest),
  clip("flex", "social",
    reach, [6, 165], [7, 185], [8, 560, "glint"], [7, 185], [6, 165], pocket, rest),
  clip("stretch", "stretch",
    reach, [0, 155], [1, 170], [2, 160], [3, 140], [4, 155], [5, 210], [6, 770, "breathe"],
    [5, 180], [7, 315], [8, 200], [2, 130], [1, 160], [0, 155], pocket, rest),
  clip("music", "music",
    reach, [0, 125], [1, 115], [2, 120], [3, 110], [4, 120], [5, 155], [6, 160],
    [7, 340, "notes"], [8, 250], [7, 210], [6, 160], [5, 130], [4, 105], [3, 90],
    [2, 95], [1, 100], [0, 105], pocket, rest),
  clip("sketch", "sketch",
    reach, [0, 135], [1, 170], [2, 195], [3, 175], [4, 190], [5, 160], [4, 145], [5, 155],
    [6, 335], [7, 460, "bulb"], [6, 160], [8, 215], [1, 120], [0, 110], pocket, rest),
  clip("depart", "depart",
    [0, 160], [1, 160], [2, 150], [3, 165], [4, 180], [5, 190], [6, 145], [7, 410, "speed"],
    [6, 140], [8, 190], [3, 145], [2, 145], [1, 140], rest),
];

// The Q artwork has its own intermediate poses. Keep the same click order as the full figure.
const arm: Pose = ["bridge", 0, 85];
const up: Pose = ["bridge", 1, 90];
const qClips = [
  clip("photo", "photo",
    reach, [1, 95], [2, 105], ["props", 0, 85], [3, 90], [4, 90], ["props", 1, 80],
    [5, 145], [6, 330, "flash"], [5, 90], ["props", 1, 85], [4, 110],
    ["props", 2, 125], ["review", 5, 175], ["review", 4, 140], ["review", 6, 235],
    ["review", 7, 95], ["review", 3, 100], [2, 95], [1, 100], pocket, rest),
  clip("sip", "cup",
    reach, arm, ["props", 3, 105], [0, 85], [1, 85], [2, 75], [3, 65], [4, 65], [5, 70],
    [6, 75], [7, 85], [8, 95], ["coffee", 5, 145], ["coffee", 6, 490, "notes"],
    ["coffee", 5, 115], [8, 105], [7, 100], [6, 85], [5, 75], [4, 70], [3, 70], [2, 80],
    [1, 85], [0, 90], ["props", 3, 105], arm, pocket, rest),
  clip("idea", "ideas",
    reach, lift, [0, 100], [1, 110], [3, 370, "question"], [1, 90], [4, 135],
    [5, 490, "bulb"], ["sample", 3, 115], lower, pocket, rest),
  clip("peace", "signs",
    reach, lift, up, [0, 130], [1, 190], [2, 430, "sparkles"], [1, 155], [0, 120], up, lower, pocket, rest),
  clip("heart", "lean",
    reach, lift, ["signs", 3, 120], ["signs", 4, 110], [0, 80], [1, 85], [2, 455, "hearts"],
    [1, 95], [0, 100], ["signs", 4, 90], ["signs", 3, 105], lower, pocket, rest),
  clip("sleep", "sleep",
    reach, lift, up, [1, 160], [2, 440], [1, 145], [3, 240], [1, 120], up, lower, pocket, [0, 230],
    [4, 220], [5, 280], [6, 850, "sleep"], [5, 125], [7, 185], [8, 290], rest),
  clip("hello", "lean",
    reach, lift, up, ["social", 0, 115], ["social", 1, 145], [3, 100], [4, 85], [5, 335, "sparkles"],
    [4, 95], [3, 100], ["social", 1, 140], ["social", 0, 115], up, lower, pocket, rest),
  clip("shy", "signs",
    reach, lift, up, [0, 110], [7, 185], [8, 600, "hearts"], [7, 150], [0, 100], up, lower, pocket, [6, 240], rest),
  clip("surprise", "lean",
    reach, ["ideas", 6, 155], [6, 365, "surprise"], [7, 240], [8, 165], arm, pocket, rest),
  clip("review", "review",
    reach, ["photo", 1, 120], [3, 110], [7, 100], [4, 145], [5, 380], [4, 155], [6, 405, "sparkles"],
    [7, 115], [3, 105], ["photo", 2, 95], ["photo", 1, 120], pocket, rest),
  clip("watch", "social",
    reach, [3, 180], [4, 520], [5, 325, "surprise"], [3, 155], pocket, rest),
  clip("flex", "social",
    reach, [6, 120], up, ["bridge", 8, 120], [7, 165], [8, 540, "glint"], [7, 150],
    ["bridge", 8, 115], up, [6, 110], pocket, rest),
  clip("stretch", "stretch",
    reach, [0, 130], [2, 150], [3, 150], [4, 180], [5, 235], [6, 790, "breathe"],
    [5, 180], [7, 330], ["bridge", 6, 155], ["bridge", 7, 145], [8, 175], [1, 165], arm, pocket, rest),
  clip("music", "music",
    reach, arm, [0, 90], ["props", 6, 80], [1, 105], [2, 110], [3, 100], ["bridge", 4, 85],
    [4, 90], [5, 135], ["bridge", 5, 100], ["props", 7, 105], [6, 150], [7, 340, "notes"], [8, 280], [6, 150],
    ["props", 7, 105], ["bridge", 5, 95], [5, 120], [4, 95], ["bridge", 4, 85], [3, 90], [2, 95], [1, 95],
    ["props", 6, 90], [0, 100], arm, pocket, rest),
  clip("sketch", "sketch",
    reach, [0, 135], [1, 170], [2, 195], ["props", 8, 145], [4, 185], [5, 155], [4, 150],
    [5, 155], ["props", 8, 160], [6, 290], [7, 430, "bulb"], [6, 160], [8, 185], [1, 115], [0, 110], pocket, rest),
  clip("depart", "depart",
    reach, lift, [1, 160], [2, 150], [3, 165], [4, 180], [5, 190], [6, 145], [7, 410, "speed"],
    [6, 150], [5, 130], [8, 190], lower, pocket, rest),
];

// The watch hand passes the waist in both directions. Split the existing
// pocket-to-chest interval so the gesture and its emote keep their timing.
export const chibiActions = bodyActions.map(action => {
  const sequence = qClips.find(q => q.name === action.name) ?? action;
  const frames: Pose[] = [];
  for (let i = 0; i < sequence.frames.length; i++) {
    const pose = sequence.frames[i];
    const next = sequence.frames[i + 1];
    if (pose === reach && next === lift) {
      frames.push(["sample", 1, 70], ["bridge", 2, 65], ["sample", 2, 70]);
      i++;
    } else if (pose === lower && next === pocket) {
      frames.push(["sample", 2, 75], ["bridge", 2, 70], ["sample", 1, 80]);
      i++;
    } else frames.push(pose);
  }
  return sequenceFromFrames(sequence.name, frames);
});
