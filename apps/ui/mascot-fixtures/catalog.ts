import devinV3Directions from "./memocard-devin-v3-directions.webp";
import devinV3Reactions from "./memocard-devin-v3-closed.webp";
import devinBodyDirections from "./memocard-devin-v3-body-directions.webp";
import devinBodyReactions from "./memocard-devin-v3-body-photo.webp";
import devinQDirections from "./memocard-devin-q-directions.webp";
import devinQReactions from "./memocard-devin-q-photo.webp";
import miaPortraitDirections from "./memocard-mia-portrait-directions.webp";
import miaPortraitReactions from "./memocard-mia-portrait-reactions.webp";
import yubaiDirections from "./memocard-yubai-directions.webp";
import yubaiReactions from "./memocard-yubai-reactions.webp";
import cocoPortraitDirections from "./memocard-coco-portrait-directions.webp";
import cocoPortraitReactions from "./memocard-coco-portrait-reactions.webp";
import jianweiPortraitDirections from "./memocard-jianwei-breeze-portrait-directions.webp";
import jianweiPortraitReactions from "./memocard-jianwei-breeze-portrait-reactions.webp";
import jianweiDirections from "./memocard-jianwei-breeze-directions.webp";
import jianweiReactions from "./memocard-jianwei-breeze-reactions.webp";
import atuoPortraitDirections from "./memocard-atuo-portrait-directions.webp";
import atuoPortraitReactions from "./memocard-atuo-portrait-reactions.webp";
import xiaojingPortraitDirections from "./memocard-xiaojing-portrait-directions.webp";
import xiaojingPortraitReactions from "./memocard-xiaojing-portrait-reactions.webp";
import atuoDirections from "./memocard-atuo-directions.webp";
import atuoReactions from "./memocard-atuo-reactions.webp";
import xiaojingDirections from "./memocard-xiaojing-directions.webp";
import xiaojingReactions from "./memocard-xiaojing-reactions.webp";
import qingyePortraitDirections from "./memocard-qingye-portrait-directions.webp";
import qingyePortraitReactions from "./memocard-qingye-portrait-reactions.webp";
import xiaomanPortraitDirections from "./memocard-xiaoman-portrait-directions.webp";
import xiaomanPortraitReactions from "./memocard-xiaoman-portrait-reactions.webp";
import qingyeDirections from "./memocard-qingye-directions.webp";
import qingyeReactions from "./memocard-qingye-reactions.webp";
import xiaomanDirections from "./memocard-xiaoman-directions.webp";
import xiaomanReactions from "./memocard-xiaoman-reactions.webp";
import blackPenDirections from "./memocard-final-black-pen-directions.webp";
import blackPenReactions from "./memocard-final-black-pen-reactions.webp";
import typewriterDirections from "./memocard-typewriter-directions.webp";
import typewriterReactions from "./memocard-typewriter-reactions.webp";
import cameraDirections from "./memocard-camera-directions.webp";
import cameraReactions from "./memocard-camera-reactions.webp";
import foxDirections from "./memocard-fox-directions.webp";
import foxReactions from "./memocard-fox-reactions.webp";
import owlDirections from "./memocard-owl-directions.webp";
import owlReactions from "./memocard-owl-reactions.webp";
import lampDirections from "./memocard-lamp-directions.webp";
import lampReactions from "./memocard-lamp-reactions.webp";
import motuanDirections from "./memocard-motuan-directions.webp";
import motuanReactions from "./memocard-motuan-reactions.webp";
import kakaDirections from "./memocard-kaka-directions.webp";
import kakaReactions from "./memocard-kaka-reactions.webp";
import manmanDirections from "./memocard-manman-directions.webp";
import manmanReactions from "./memocard-manman-reactions.webp";
import finalDirections from "./memocard-final-directions.webp";
import finalReactions from "./memocard-final-reactions.webp";
import primaryDirections from "./memocard-primary-directions.webp";
import primaryReactions from "./memocard-primary-reactions.webp";
import ideaDirections from "./memocard-idea-directions.webp";
import ideaReactions from "./memocard-idea-reactions.webp";
import crtDirections from "./crt-directions.webp";
import crtReactions from "./crt-reactions.webp";
import droneDirections from "./drone-directions.webp";
import droneReactions from "./drone-reactions.webp";
import gearbotDirections from "./gearbot-directions.webp";
import gearbotReactions from "./gearbot-reactions.webp";
import knightDirections from "./knight-directions.webp";
import knightReactions from "./knight-reactions.webp";
import radioDirections from "./radio-directions.webp";
import radioReactions from "./radio-reactions.webp";
import scoutDirections from "./scout-directions.webp";
import scoutReactions from "./scout-reactions.webp";
import toasterDirections from "./toaster-directions.webp";
import toasterReactions from "./toaster-reactions.webp";

// Shared artwork fixtures; both preview generations use the same unchanged sheets.
export const mascots = [
  { id: "memocard-devin-v3-portrait", name: "阿迪 Devin · 头像", description: "点击轮换 12 组动作", directions: devinV3Directions, reactions: devinV3Reactions, size: 180 },
  { id: "memocard-devin-v3-body", name: "阿迪 Devin · 全身", description: "点击轮换 20 组动作", directions: devinBodyDirections, reactions: devinBodyReactions, size: 180 },
  { id: "memocard-devin-q", name: "阿迪 Devin · Q 版全身", description: "点击轮换 20 组动作", directions: devinQDirections, reactions: devinQReactions, size: 180 },
  { id: "memocard-mia-portrait", name: "米娅 Mia · 头像", description: "点击轮换 6 种表情", directions: miaPortraitDirections, reactions: miaPortraitReactions, size: 180 },
  { id: "memocard-yubai", name: "米娅 Mia", description: "精致、优雅、有亲和力", directions: yubaiDirections, reactions: yubaiReactions, size: 160 },
  { id: "memocard-coco-portrait", name: "可可 Coco · 新版头像", description: "点击轮换 7 种表情", directions: cocoPortraitDirections, reactions: cocoPortraitReactions, size: 180 },
  { id: "memocard-jianwei-breeze-portrait", name: "可可 Coco · 头像版", description: "开朗、时尚、热爱生活", directions: jianweiPortraitDirections, reactions: jianweiPortraitReactions, size: 180 },
  { id: "memocard-jianwei-breeze", name: "可可 Coco", description: "开朗、时尚、热爱生活", directions: jianweiDirections, reactions: jianweiReactions, size: 160 },
  { id: "memocard-atuo-portrait", name: "大麦 Max · 头像版", description: "活力十足、积极阳光", directions: atuoPortraitDirections, reactions: atuoPortraitReactions, size: 180 },
  { id: "memocard-xiaojing-portrait", name: "琪琪 Kiki · 头像版", description: "好奇、俏皮、喜欢探索", directions: xiaojingPortraitDirections, reactions: xiaojingPortraitReactions, size: 180 },
  { id: "memocard-atuo", name: "大麦 Max", description: "活力十足、积极阳光", directions: atuoDirections, reactions: atuoReactions },
  { id: "memocard-xiaojing", name: "琪琪 Kiki", description: "好奇、俏皮、喜欢探索", directions: xiaojingDirections, reactions: xiaojingReactions },
  { id: "memocard-qingye-portrait", name: "阿凯 Kai · 头像版", description: "随性、有点酷", directions: qingyePortraitDirections, reactions: qingyePortraitReactions, size: 180 },
  { id: "memocard-xiaoman-portrait", name: "桃桃 Momo · 头像版", description: "温暖、可爱、治愈", directions: xiaomanPortraitDirections, reactions: xiaomanPortraitReactions, size: 180 },
  { id: "memocard-qingye", name: "阿凯 Kai", description: "随性、有点酷", directions: qingyeDirections, reactions: qingyeReactions },
  { id: "memocard-xiaoman", name: "桃桃 Momo", description: "温暖、可爱、治愈", directions: xiaomanDirections, reactions: xiaomanReactions },
  { id: "memocard-final-black-pen", name: "MemoCard · 黑笔最终版", description: "腮红招手 · 黑银色笔与圆脚", directions: blackPenDirections, reactions: blackPenReactions },
  { id: "memocard-typewriter", name: "回车", description: "夹着暖白信纸的墨绿打字机", directions: typewriterDirections, reactions: typewriterReactions },
  { id: "memocard-camera", name: "留影", description: "系着棕色皮腕带的银色胶片相机", directions: cameraDirections, reactions: cameraReactions },
  { id: "memocard-fox", name: "秋尾", description: "尾尖落着银杏叶的赤狐", directions: foxDirections, reactions: foxReactions },
  { id: "memocard-owl", name: "白羽", description: "栖在皮面笔记本上的仓鸮", directions: owlDirections, reactions: owlReactions },
  { id: "memocard-lamp", name: "青灯", description: "深绿珐琅与黄铜制成的阅读灯", directions: lampDirections, reactions: lampReactions },
  { id: "memocard-motuan", name: "墨团", description: "守着便笺打盹的小黑猫", directions: motuanDirections, reactions: motuanReactions },
  { id: "memocard-kaka", name: "咔咔", description: "喜欢拍下晴天的拍立得", directions: kakaDirections, reactions: kakaReactions },
  { id: "memocard-manman", name: "慢慢", description: "背着纸卷和书签的小蜗牛", directions: manmanDirections, reactions: manmanReactions },
  { id: "memocard-final-black-pen", name: "MemoCard · 黑笔渐隐版", description: "底部柔化 · 渐隐融入页面", directions: blackPenDirections, reactions: blackPenReactions, fade: true },
  { id: "memocard-final", name: "MemoCard · 最终版", description: "闭眼招手 · 铅笔与圆脚", directions: finalDirections, reactions: finalReactions },
  { id: "memocard-primary", name: "MemoCard", description: "记录与陪伴 · 铅笔与咖啡", directions: primaryDirections, reactions: primaryReactions },
  { id: "memocard-primary", name: "MemoCard · 渐隐版", description: "底部柔化 · 渐隐融入页面", directions: primaryDirections, reactions: primaryReactions, fade: true },
  { id: "memocard-idea", name: "MemoCard · 带脚版", description: "灵感陪伴 · 铅笔与灯泡", directions: ideaDirections, reactions: ideaReactions },
  { id: "crt", name: "CRT", description: "复古显示器", directions: crtDirections, reactions: crtReactions },
  { id: "drone", name: "Drone", description: "紫色机器人", directions: droneDirections, reactions: droneReactions },
  { id: "gearbot", name: "Gearbot", description: "齿轮机器人", directions: gearbotDirections, reactions: gearbotReactions },
  { id: "knight", name: "Knight", description: "蓝羽骑士", directions: knightDirections, reactions: knightReactions },
  { id: "radio", name: "Radio", description: "复古收音机", directions: radioDirections, reactions: radioReactions },
  { id: "scout", name: "Scout", description: "侦察机器人", directions: scoutDirections, reactions: scoutReactions },
  { id: "toaster", name: "Toaster", description: "吐司机机器人", directions: toasterDirections, reactions: toasterReactions },
];
