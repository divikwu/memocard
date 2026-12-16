const clicks = ["photo", "coffee", "glasses", "idea", "peace", "heart", "sleep"] as const;
const rests = ["coffee", "idea", "hair", "sleep"] as const;
export type Action = typeof clicks[number] | typeof rests[number];

// Contact, release, hand down and reduced-motion still (milliseconds).
const beats = {
  photo: [470, 670, 1130, 550],
  coffee: [500, 970, 1440, 780],
  glasses: [365, 640, 1050, 520],
  idea: [370, 965, 1380, 920],
  peace: [390, 935, 1350, 615],
  heart: [390, 1020, 1440, 720],
  sleep: [740, 1810, 2300, 1300],
  hair: [510, 860, 1380, 640],
};

function ease(t: number) {
  const x = Math.max(0, Math.min(1, t));
  return x * x * (3 - 2 * x);
}

export function pulse(t: number, start: number, peak: number, hold: number, end: number) {
  return ease((t - start) / (peak - start)) * (1 - ease((t - hold) / (end - hold)));
}

// Exact critically damped response. A reversal keeps the incoming velocity.
export function axis(speed: number) {
  let value = 0, velocity = 0;
  return (target: number, dt: number | undefined) => {
    if (dt === undefined) { velocity = 0; value = target; return value; }
    const decay = Math.exp(-speed * dt);
    const offset = value - target;
    const impulse = velocity + speed * offset;
    value = target + (offset + impulse * dt) * decay;
    velocity = (velocity - impulse * speed * dt) * decay;
    return value;
  };
}

export function performanceTrack(origin: number) {
  let action: Action | undefined;
  let lastTap = -Infinity, count = 0, start = origin;
  let release: number | undefined, pending = false, idle = false;
  let nextIdle = origin + 5000 + Math.random() * 2000;
  const recent: Action[] = [];

  function tap(now: number, reduced: boolean) {
    count = now - lastTap < 1600 ? (count + 1) % clicks.length : 0;
    lastTap = now;
    nextIdle = now + 8000 + Math.random() * 5000;
    if (reduced) {
      action = clicks[count];
      start = now;
      idle = false;
      return;
    }
    pending = true;
    if (action) release ??= now;
  }

  function sample(now: number, centered: boolean, reduced: boolean) {
    if (action && (now - start >= (reduced ? 1050 : beats[action][2] + 280)
      || (release !== undefined && now - release >= 285))) {
      action = undefined;
      release = undefined;
    }
    if (idle && action && !centered) release ??= now;
    if (!action && pending && now - lastTap >= 210) {
      pending = idle = false;
      action = clicks[count];
      start = now;
    }
    if (!action && !pending && !reduced && centered && now >= nextIdle) {
      const options = rests.filter(a => !recent.includes(a));
      action = recent.length ? options[Math.floor(Math.random() * options.length)] : "coffee";
      recent.unshift(action);
      recent.splice(2);
      idle = true;
      start = now;
      nextIdle = now + beats[action][2] + 8000 + Math.random() * 5000;
    }
    const [up, down, end, still] = beats[action ?? "photo"];
    const t = reduced ? still : (release ?? now) - start;
    const weight = release === undefined ? 1 : 1 - ease((now - release) / 285);
    const lift = action ? weight * pulse(t, action === "sleep" ? 310 : 0, up, down, end) : 0;
    const focus = pending || reduced ? 1 : action ? weight * (1 - ease((t - down) / (end - down))) : 0;
    const blink = !reduced && count === 0 ? pulse(now - lastTap, 0, 64, 86, 195) : 0;
    return { action, t, weight, lift, focus, blink, gesture: pending ? "click" : action ? idle ? "idle" : "click" : undefined };
  }
  return { tap, sample };
}

export type Beat = ReturnType<ReturnType<typeof performanceTrack>["sample"]>;
