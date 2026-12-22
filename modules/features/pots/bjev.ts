// 把公司内的 jev（bjev）交给 pi 当决策模型，pots 才能拿它当 bot 的 judge。
//
// bjev 说的是 System One 协议，但线上一处不一样：pi 的问题类型 `bool` 在 bjev
// 上叫 `noul`（发送 `{"type":"noul"}`，回答 `{"type":"noul","noul":0.99}`），
// 而且 `model` 必须正好是 `bjev`（别的值是 400 unknown_model）。所以这里自带一个
// classify 实现做这两处翻译，pi 那边仍然是标准的 bool 问题/概率答案。
//
// 为什么不用 models.json：那里不能声明 classifier 模型（ModelConfigSchema 的
// provider 只有 models/modelOverrides，model 没有 type 字段），只能靠扩展。
// 为什么不复用 pi 的 typesafe-system-one 实现：它已经会做 bool↔noul，但需要从
// @earendil-works/pi-ai/api/... 导入，而这个文件由 Nix 放在 ~/.pots/extensions/
// 下，那里没有 node_modules；自带一个 fetch 就什么都不依赖。
//
// 鉴权走 pi 的凭据存储（~/.pi/agent/auth.json 里已有 bjev 那条），不读环境变量，
// 这样 systemd 的 pots unit 不需要任何 secret。
const BASE = "https://bjev.bytedance.net:8443/api/v1";

/** pi 的问题类型 → bjev 的线上类型。bjev 只认 noul / choice / score / box。 */
const wireQuestion = (question) => ({ ...question, type: question.type === "bool" ? "noul" : question.type });

/** bjev 的答案 → pi 的答案。 */
const wireAnswer = (raw) => {
  if (raw?.type === "noul") return { type: "bool", probability: raw.noul };
  if (raw?.type === "choice") return { type: "choice", choice: raw.choice, probabilities: raw.probabilities, confidence: raw.confidence };
  if (raw?.type === "score") return { type: "score", score: raw.score, confidence: raw.confidence };
  throw new Error(`bjev answered an unknown question type: ${JSON.stringify(raw)}`);
};

const usage = (tokens) => {
  const input = tokens?.input_tokens ?? 0;
  const output = tokens?.output_tokens ?? 0;
  return { input, output, cacheRead: 0, cacheWrite: 0, totalTokens: input + output, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
};

export default function (pi) {
  pi.registerProvider("bjev", {
    name: "ByteDance Jev",
    baseUrl: BASE,
    models: [
      {
        type: "classifier",
        id: "bjev",
        name: "bjev",
        api: "bjev-system-one",
        baseUrl: BASE,
        input: ["text", "image"],
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
        contextWindow: 32768,
      },
    ],
    classifiers: {
      "bjev-system-one": {
        classify: async (model, context, options) => {
          const questions = Object.fromEntries(Object.entries(context.questions).map(([name, question]) => [name, wireQuestion(question)]));
          const response = await fetch(`${model.baseUrl}/systemone`, {
            method: "POST",
            headers: { authorization: `Bearer ${options.apiKey}`, "content-type": "application/json" },
            // bjev 的 /systemone 接受顶层 images：只认 "data:image/(png|jpeg|webp);base64,..."
            // 形式的字符串（实测 2026-12-22：8x8 纯红 PNG + 问是否红色 -> noul 0.9995，
            // 不带图同问 0.407）。网关只有在模型 input 含 "image" 时才会把图交进来。
            body: JSON.stringify({
              model: model.id,
              state: context.state,
              questions,
              ...(context.images?.length
                ? { images: context.images.map((image) => `data:${image.mimeType};base64,${image.data}`) }
                : {}),
            }),
            signal: options.signal,
          });
          if (!response.ok) throw new Error(`bjev returned ${response.status}: ${(await response.text()).slice(0, 300)}`);
          const body = await response.json();
          return {
            api: model.api,
            provider: model.provider,
            model: model.id,
            answers: Object.fromEntries(Object.entries(body.answers ?? {}).map(([name, raw]) => [name, wireAnswer(raw)])),
            stopReason: "stop",
            timestamp: Date.now(),
            ...(body.usage ? { usage: usage(body.usage) } : {}),
          };
        },
      },
    },
  });
}
