import express from "express";
import cors from "cors";
import dotenv from "dotenv";
import { S3Client, PutObjectCommand } from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import { initializeApp, cert } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";
import { readFileSync } from "node:fs";
import { createHash, randomUUID } from "node:crypto";
import { resolve } from "node:path";
import agoraToken from "agora-token";

dotenv.config();

const app = express();
const port = Number(process.env.PORT || 3000);

app.use(cors());
app.use(express.json({ limit: "1mb" }));

const serviceAccountJson =
  process.env.FIREBASE_SERVICE_ACCOUNT ||
  (process.env.FIREBASE_SERVICE_ACCOUNT_PATH
    ? readFileSync(resolve(process.env.FIREBASE_SERVICE_ACCOUNT_PATH), "utf8")
    : null);
if (!serviceAccountJson) {
  throw new Error(
    "FIREBASE_SERVICE_ACCOUNT သို့မဟုတ် FIREBASE_SERVICE_ACCOUNT_PATH ကို backend/.env ထဲထည့်ပါ။",
  );
}
const serviceAccount = JSON.parse(serviceAccountJson);
initializeApp({ credential: cert(serviceAccount) });
const firebaseAuth = getAuth();
const firebaseDb = getFirestore();
const { RtcRole, RtcTokenBuilder } = agoraToken;

const r2AccountId = process.env.R2_ACCOUNT_ID;
const r2AccessKeyId = process.env.R2_ACCESS_KEY_ID;
const r2SecretAccessKey = process.env.R2_SECRET_ACCESS_KEY;
const r2BucketName = process.env.R2_BUCKET_NAME;
const r2PublicBaseUrl = (process.env.R2_PUBLIC_BASE_URL || "").replace(/\/+$/, "");
const supabaseUrl = (process.env.SUPABASE_URL || "").replace(/\/+$/, "");
const supabaseSecretKey = process.env.SUPABASE_SECRET_KEY;
if (
  !r2AccountId ||
  !r2AccessKeyId ||
  !r2SecretAccessKey ||
  !r2BucketName ||
  !r2PublicBaseUrl
) {
  throw new Error("R2 သတ်မှတ်ချက်များကို backend/.env ထဲတွင် စစ်ဆေးပါ။");
}
const r2 = new S3Client({
  region: "auto",
  endpoint: `https://${r2AccountId}.r2.cloudflarestorage.com`,
  forcePathStyle: true,
  credentials: {
    accessKeyId: r2AccessKeyId,
    secretAccessKey: r2SecretAccessKey,
  },
});

const imageTypes = new Map([
  ["image/jpeg", { extension: "jpg", maxBytes: 8 * 1024 * 1024 }],
  ["image/png", { extension: "png", maxBytes: 8 * 1024 * 1024 }],
  ["image/webp", { extension: "webp", maxBytes: 8 * 1024 * 1024 }],
]);
const uploadPolicies = new Map([
  ["chat", new Map([
    ...imageTypes,
    ["video/mp4", { extension: "mp4", maxBytes: 100 * 1024 * 1024 }],
    ["video/quicktime", { extension: "mov", maxBytes: 100 * 1024 * 1024 }],
    ["video/webm", { extension: "webm", maxBytes: 100 * 1024 * 1024 }],
    ["audio/mp4", { extension: "m4a", maxBytes: 25 * 1024 * 1024 }],
    ["audio/aac", { extension: "aac", maxBytes: 25 * 1024 * 1024 }],
    ["audio/mpeg", { extension: "mp3", maxBytes: 25 * 1024 * 1024 }],
    ["audio/wav", { extension: "wav", maxBytes: 25 * 1024 * 1024 }],
    ["audio/ogg", { extension: "ogg", maxBytes: 25 * 1024 * 1024 }],
  ])],
  ["post", new Map([
    ...imageTypes,
    ["video/mp4", { extension: "mp4", maxBytes: 250 * 1024 * 1024 }],
    ["video/quicktime", { extension: "mov", maxBytes: 250 * 1024 * 1024 }],
    ["video/webm", { extension: "webm", maxBytes: 250 * 1024 * 1024 }],
  ])],
  ["avatar", imageTypes],
  ["banner", imageTypes],
]);

async function requireFirebaseUser(req, res, next) {
  const authorization = req.headers.authorization || "";
  if (!authorization.startsWith("Bearer ")) {
    return res.status(401).json({ error: "အကောင့်ဝင်ပြီးမှ ဆက်လက်လုပ်ဆောင်နိုင်ပါသည်။" });
  }

  try {
    const idToken = authorization.substring("Bearer ".length);
    req.firebaseUser = await firebaseAuth.verifyIdToken(idToken);
    return next();
  } catch (error) {
    console.error("Firebase ID token verification failed:", error.message);
    return res.status(401).json({ error: "အကောင့်အတည်ပြုမရပါ။ ပြန်ဝင်ပြီး ထပ်ကြိုးစားပါ။" });
  }
}

app.post("/api/agora-token", requireFirebaseUser, async (req, res) => {
  const { chatId, callId } = req.body;
  if (
    typeof chatId !== "string" ||
    chatId.length === 0 ||
    typeof callId !== "string" ||
    callId.length === 0
  ) {
    return res.status(400).json({ error: "Call အချက်အလက်များ မပြည့်စုံပါ။" });
  }

  const appId = process.env.AGORA_APP_ID;
  const appCertificate = process.env.AGORA_APP_CERTIFICATE;
  if (!appId || !appCertificate) {
    return res.status(503).json({ error: "Agora backend သတ်မှတ်ချက်များ မရှိပါ။" });
  }

  try {
    const chatSnapshot = await firebaseDb.collection("chats").doc(chatId).get();
    const chat = chatSnapshot.data();
    const activeCall = chat?.activeCall;
    if (
      !chat?.participantIds?.includes(req.firebaseUser.uid) ||
      activeCall?.callId !== callId ||
      !["ringing", "connecting", "connected"].includes(activeCall.status)
    ) {
      return res.status(403).json({ error: "ဤ call ကို ဝင်ခွင့်မရှိပါ။" });
    }

    const channelName = activeCall.channelName;
    if (
      typeof channelName !== "string" ||
      channelName.length === 0 ||
      Buffer.byteLength(channelName, "utf8") >= 64
    ) {
      return res.status(400).json({ error: "Agora channel အမည် မမှန်ကန်ပါ။" });
    }

    const uid = createHash("sha256")
      .update(req.firebaseUser.uid)
      .digest()
      .readUInt32BE(0) || 1;
    const token = RtcTokenBuilder.buildTokenWithUid(
      appId,
      appCertificate,
      channelName,
      uid,
      RtcRole.PUBLISHER,
      3600,
      3600,
    );

    return res.json({ appId, channelName, token, uid });
  } catch (error) {
    console.error("Agora token generation failed:", error);
    return res.status(500).json({ error: "Agora token ထုတ်မရပါ။" });
  }
});

const modeInstructions = {
  general: "အထွေထွေ အကူအညီကို ရှင်းလင်းပြီး ယဉ်ကျေးစွာပေးပါ။",
  writing: "စာရေးခြင်း၊ စာပြင်ခြင်းနှင့် စာသားအကြံပေးခြင်းကို ကူညီပါ။",
  study: "သင်ခန်းစာကို အဆင့်လိုက် နားလည်လွယ်အောင် ရှင်းပြပါ။",
  translate: "ဘာသာပြန်ရာတွင် မူရင်းအဓိပ္ပာယ်ကို ထိန်းသိမ်းပါ။",
};

app.post("/api/storage/presign", requireFirebaseUser, async (req, res) => {
  const { category, contentType, size } = req.body;
  const filePolicy = uploadPolicies.get(category)?.get(contentType);
  if (
    !filePolicy ||
    !Number.isSafeInteger(size) ||
    size <= 0 ||
    size > filePolicy.maxBytes
  ) {
    return res.status(400).json({ error: "ဖိုင်အမျိုးအစား သို့မဟုတ် အရွယ်အစား မမှန်ကန်ပါ။" });
  }

  try {
    const objectKey =
      `users/${req.firebaseUser.uid}/${category}/${randomUUID()}.${filePolicy.extension}`;
    const command = new PutObjectCommand({
      Bucket: r2BucketName,
      Key: objectKey,
      ContentType: contentType,
      ContentLength: size,
      CacheControl: "public, max-age=31536000, immutable",
    });
    const uploadUrl = await getSignedUrl(r2, command, { expiresIn: 300 });
    const encodedKey = objectKey.split("/").map(encodeURIComponent).join("/");

    return res.json({
      uploadUrl,
      publicUrl: `${r2PublicBaseUrl}/${encodedKey}`,
    });
  } catch (error) {
    console.error("R2 upload URL generation failed:", error);
    return res.status(502).json({ error: "R2 upload URL ထုတ်မရပါ။" });
  }
});

app.get("/api/storage/test-r2", async (_req, res) => {
  const missing = [
    ["R2_ACCOUNT_ID", r2AccountId],
    ["R2_ACCESS_KEY_ID", r2AccessKeyId],
    ["R2_SECRET_ACCESS_KEY", r2SecretAccessKey],
    ["R2_BUCKET_NAME", r2BucketName],
    ["R2_PUBLIC_BASE_URL", r2PublicBaseUrl],
  ].filter(([, value]) => !value).map(([name]) => name);
  if (missing.length > 0) {
    return res.status(503).json({ error: "R2 env thiếu", missing });
  }

  try {
    await r2.send(new PutObjectCommand({
      Bucket: r2BucketName,
      Key: ".sukachat-r2-connectivity-test",
      Body: "ok",
      ContentType: "text/plain",
      ContentLength: 2,
    }));
    return res.json({ ok: true, bucket: r2BucketName });
  } catch (error) {
    return res.status(502).json({
      error: "R2_CONNECTION_FAILED",
      code: error.name || null,
      status: error.$metadata?.httpStatusCode || null,
      message: error.message || null,
    });
  }
});

app.put(
  "/api/storage/upload",
  express.raw({ type: "*/*", limit: "250mb" }),
  requireFirebaseUser,
  async (req, res) => {
    const category = typeof req.query.category === "string"
      ? req.query.category
      : "";
    const contentType = typeof req.query.contentType === "string"
      ? req.query.contentType
      : "";
    const size = Number(req.query.size);
    const filePolicy = uploadPolicies.get(category)?.get(contentType);

    if (
      !filePolicy ||
      !Number.isSafeInteger(size) ||
      size <= 0 ||
      size > filePolicy.maxBytes
    ) {
      return res.status(400).json({
        error: "ဖိုင်အမျိုးအစား သို့မဟုတ် အရွယ်အစား မမှန်ကန်ပါ။",
      });
    }

    if (
      !Buffer.isBuffer(req.body) ||
      req.body.length !== size ||
      Number(req.headers["content-length"]) !== size
    ) {
      return res.status(400).json({ error: "ဖိုင်အရွယ်အစား မပြည့်စုံပါ။" });
    }

    try {
      const objectKey =
        `users/${req.firebaseUser.uid}/${category}/${randomUUID()}.${filePolicy.extension}`;
      const encodedKey = objectKey.split("/").map(encodeURIComponent).join("/");
      try {
        await r2.send(new PutObjectCommand({
          Bucket: r2BucketName,
          Key: objectKey,
          Body: req.body,
          ContentType: contentType,
          ContentLength: size,
          CacheControl: "public, max-age=31536000, immutable",
        }));
        return res.json({ publicUrl: `${r2PublicBaseUrl}/${encodedKey}` });
      } catch (r2Error) {
        console.error("R2 upload failed, trying Supabase:", r2Error.message);
        if (!supabaseUrl || !supabaseSecretKey) {
          throw r2Error;
        }
        const supabaseResponse = await fetch(
          `${supabaseUrl}/storage/v1/object/avatars/${encodedKey}`,
          {
            method: "POST",
            headers: {
              Authorization: `Bearer ${supabaseSecretKey}`,
              apikey: supabaseSecretKey,
              "Content-Type": contentType,
              "Content-Length": String(size),
              "Cache-Control": "public, max-age=31536000, immutable",
              "x-upsert": "false",
            },
            body: req.body,
          },
        );
        if (!supabaseResponse.ok) {
          const details = await supabaseResponse.text();
          console.error("Supabase upload failed:", details);
          throw r2Error;
        }
        return res.json({
          publicUrl: `${supabaseUrl}/storage/v1/object/public/avatars/${encodedKey}`,
        });
      }
    } catch (error) {
      console.error("R2 server upload failed:", error);
      return res.status(502).json({ error: "R2 သို့ ဖိုင်တင်မရပါ။" });
    }
  },
);

// Existing Suka AI endpoint.
app.post("/api/ai-chat", async (req, res) => {
  try {
    const { mode, messages } = req.body;

    if (!Array.isArray(messages) || messages.length === 0) {
      return res.status(400).json({ error: "messages များ လိုအပ်ပါသည်။" });
    }

    const safeMessages = messages
      .filter(
        (message) =>
          ["user", "assistant"].includes(message.role) &&
          typeof message.content === "string",
      )
      .slice(-20)
      .map((message) => ({
        role: message.role,
        content: message.content.slice(0, 4000),
      }));

    const systemInstruction =
      "Your name is Suka AI. Reply mainly in Burmese, politely, clearly, and concisely. " +
      (modeInstructions[mode] || modeInstructions.general);

    const baseUrl = (process.env.AI_BASE_URL || "").replace(/\/+$/, "");
    if (!baseUrl || !process.env.AI_API_KEY || !process.env.AI_MODEL) {
      return res.status(500).json({ error: "AI backend သတ်မှတ်ချက်များကို စစ်ဆေးပါ။" });
    }

    const aiResponse = await fetch(`${baseUrl}/chat/completions`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${process.env.AI_API_KEY}`,
      },
      body: JSON.stringify({
        model: process.env.AI_MODEL,
        messages: [
          { role: "system", content: systemInstruction },
          ...safeMessages,
        ],
        //temperature: 0.7,
      }),
    });

    const result = await aiResponse.json();

    if (!aiResponse.ok) {
      console.error("AI provider error:", result);
      return res.status(502).json({ error: "AI service မှ အမှားပြန်လာပါသည်။" });
    }

    const reply = result.choices?.[0]?.message?.content;
    if (!reply) {
      return res.status(502).json({ error: "AI အဖြေကို မရရှိပါ။" });
    }

    return res.json({ reply });
  } catch (error) {
    console.error(error);
    return res.status(500).json({ error: "Backend server အမှားဖြစ်နေပါသည်။" });
  }
});

app.get("/api/health", (_req, res) => {
  res.json({ ok: true });
});

app.use((error, _req, res, _next) => {
  console.error("Request error:", error);
  return res.status(500).json({ error: "Backend server အမှားဖြစ်နေပါသည်။" });
});

app.listen(port, "0.0.0.0", () => {
  console.log(`SukaChat backend running at http://localhost:${port}`);
});
