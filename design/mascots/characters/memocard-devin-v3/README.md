# 阿迪 Devin · V3 头像

阿迪是 28 岁的设计师，温和自信，喜欢摄影、冰美式、健身和旅行。平时闭唇浅笑，和人打招呼时才露齿。灵感来时先有片刻疑惑，再抬眉笑开。思考则在托腮时多停留一会儿。

[本地交互页面](http://127.0.0.1:5182/mascots.html?theme=light) · [动作合集](previews/all.gif) · [透明母版](portrait.png)

## 素材与播放

- 正面使用用户提供的 portrait.png。front-half.png、front-closed.png 以同一张图独立绘制，替换半闭眼和闭眼图集的中央格。其余八向保持转头角度眨眼。gaze.png 是眼睛先看的过渡姿势。
- 每张源图为 1254 × 1254 透明 PNG。在本目录用 ImageMagick 7 执行 `bash pack.sh`，按各帧肩线、发顶和领口定位，统一底部渐隐，输出到 apps/ui/mascot-fixtures/memocard-devin-v3-*.webp。每张图集 3 × 3 格，每格 360 × 360。
- 页面用 DevinV3.tsx 播放整帧。时序见 devinV3Clips.ts。情绪符号沿用 EmoteMark。185 毫秒内连点只播放最后选中的动作，动作途中记录新视线。随机待机避开最近两组生活动作，独立于点击顺序。
- 播放时对冰美式、犯困、低头眨眼和正面闭眼做轻微整帧亮度补偿，减小切换时的明暗跳变。原图和透明图集保留各自的光影，补偿值见 DevinV3.tsx 的 exposure。
- GIF 采样浅色页面的姿势和符号，符号取代表时刻，完整弹出和消退效果以页面为准。

## 点击顺序

[拍照](previews/photo.gif) · [冰美式](previews/sip.gif) · [推眼镜](previews/push.gif) · [灵感来了](previews/idea.gif) · [比耶](previews/peace.gif) · [比心](previews/heart.gif) · [犯困](previews/sleep.gif) · [打招呼](previews/hello.gif) · [大笑](previews/laugh.gif) · [思考](previews/think.gif) · [害羞](previews/shy.gif) · [惊喜](previews/surprise.gif)
