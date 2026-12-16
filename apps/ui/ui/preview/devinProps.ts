import { pulse, type Beat } from "./devinMotion";

export function drawProps(ctx: CanvasRenderingContext2D, studio: HTMLImageElement, hands: HTMLImageElement,
  marks: HTMLImageElement, beat: Beat, bob: number, push: number) {
  const { action, t, lift, weight } = beat;
  if (!action) return;
  const arc = Math.sin(lift * Math.PI);
  const mark = (index: number, x: number, y: number, size: number, amount: number, float = 0) => {
    if (!amount) return;
    ctx.save();
    ctx.globalAlpha = amount * weight;
    ctx.translate(x, y - float);
    const r = size * (0.34 + 0.16 * amount);
    ctx.drawImage(marks, index % 3 * 120, Math.floor(index / 3) * 120, 120, 120, -r, -r, 2 * r, 2 * r);
    ctx.restore();
  };
  function hand(column: number, row: number, x: number, y: number, angle: number, size: number) {
    ctx.save();
    ctx.translate(x + arc * 12, 160 + (y + bob - 160) * lift);
    ctx.rotate(angle - arc * 0.24);
    if (action === "hair") ctx.drawImage(hands, 254, 500, 183, 85, -9.5, 92, 29, 52);
    ctx.drawImage(hands, column * 627, row * 627, 627, 627, -size / 2, 0, size, size);
    ctx.restore();
  }
  switch (action) {
    case "photo": {
      const shutter = pulse(t, 468, 533, 555, 666);
      ctx.save();
      ctx.translate(81 + 7 * arc, 186 + (bob - 110) * lift);
      ctx.rotate(0.13 * (1 - lift) - 0.025 * lift);
      for (const side of [-1, 1]) {
        const arm = ctx.createLinearGradient(side * 28, 0, side * 54, 0);
        arm.addColorStop(0, "#ba7455");
        arm.addColorStop(0.5, "#f7b28c");
        arm.addColorStop(1, "#efad8e");
        ctx.lineWidth = 19;
        ctx.strokeStyle = arm;
        ctx.beginPath();
        ctx.moveTo(side * 40, 51);
        ctx.lineTo(side * 56, 98);
        ctx.stroke();
      }
      ctx.drawImage(studio, 0, 725, 624, 505, -53, -25, 106, 86);
      // Feather the wrist into the forearm past the lower edge of the grip.
      for (const side of [-1, 1]) {
        ctx.save();
        ctx.scale(side, 1);
        ctx.translate(42, 56);
        ctx.rotate(-0.32);
        const skin = ctx.createLinearGradient(0, -7, 0, 13);
        skin.addColorStop(0, "#db936b00");
        skin.addColorStop(0.5, "#e5a37b");
        skin.addColorStop(1, "#f5b88c00");
        ctx.fillStyle = skin;
        ctx.fillRect(-9.5, -7, 19, 20);
        ctx.restore();
      }
      ctx.restore();
      mark(5, 71, 54, 34, shutter);
      break;
    }
    case "coffee":
      ctx.save();
      ctx.translate(91 + 21 * (1 - lift), 161 + (bob - 66) * lift);
      ctx.rotate(-0.22 * lift);
      ctx.drawImage(studio, 745, 633, 435, 620, -24, -2, 54, 77);
      ctx.restore();
      mark(8, 146, 65, 39, pulse(t, 465, 610, 922, 1100), (t - 460) * 0.025);
      break;
    case "glasses":
      hand(0, 0, 128, 59 - push * 3, -0.08, 91);
      mark(2, 108, 64, 26, pulse(t, 398, 504, 550, 710));
      break;
    case "idea":
      hand(1, 1, 80, 96, 0.14, 68);
      mark(4, 31, 50, 38, pulse(t, 30, 180, 460, 629));
      mark(3, 147, 44, 44, pulse(t, 595, 790, 1210, 1450));
      break;
    case "peace":
      hand(1, 0, 144, 62, 0.17 + 0.08 * Math.sin(t / 95), 100);
      mark(1, 148, 44, 40, pulse(t, 330, 514, 860, 1040));
      break;
    case "heart":
      hand(0, 1, 122, 89, -0.1, 81);
      mark(6, 139, 74, 41, pulse(t, 370, 570, 905, 1120), (t - 400) * 0.03);
      break;
    case "sleep":
      hand(1, 1, 62, 92, -0.02, 72);
      mark(7, 143, 59, 44, pulse(t, 600, 870, 1640, 1920), (t - 600) * 0.012);
      mark(4, 34, 48, 40, pulse(t, 1910, 2060, 2270, 2510));
      break;
    case "hair":
      hand(0, 0, 120 + Math.sin(t / 60) * 3, 34, -0.23, 100);
      break;
  }
}
