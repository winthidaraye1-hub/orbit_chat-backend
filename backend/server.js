import express from "express";
import cors from "cors";
import dotenv from "dotenv";
import { S3Client, PutObjectCommand } from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";
import { initializeApp, cert } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore } from "firebase-admin/firestore";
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

function getFriendRefs(firstUid, secondUid) {
  const [first, second] = [firstUid, secondUid].sort();
  const pairId = `${first.length}:${first}${second.length}:${second}`;
  return {
    friendship: firebaseDb.collection("friendships").doc(pairId),
    request: firebaseDb.collection("friendRequests").doc(pairId),
  };
}

app.get("/api/friends", requireFirebaseUser, async (req, res) => {
  const userId = typeof req.query.userId === "string"
    ? req.query.userId
    : req.firebaseUser.uid;
  if (!userId) {
    return res.status(400).json({ error: "User ID မမှန်ကန်ပါ။" });
  }

  try {
    const [friendships, incomingRequests] = await Promise.all([
      firebaseDb.collection("friendships")
        .where("memberIds", "array-contains", userId)
        .limit(100)
        .get(),
      userId === req.firebaseUser.uid
        ? firebaseDb.collection("friendRequests")
          .where("recipientId", "==", userId)
          .limit(100)
          .get()
        : Promise.resolve(null),
    ]);
    const friends = friendships.docs
      .flatMap((doc) => doc.data().memberIds || [])
      .filter((memberId) => memberId !== userId);
    const incoming = incomingRequests?.docs
      .map((doc) => doc.data().requesterId)
      .filter((requesterId) => typeof requesterId === "string") || [];
    return res.json({ friends, incoming });
  } catch (error) {
    console.error("Friend list load failed:", error);
    return res.status(500).json({ error: "မိတ်ဆွေစာရင်း ဖတ်မရပါ။" });
  }
});

app.get("/api/friends/status", requireFirebaseUser, async (req, res) => {
  const otherUserId = req.query.userId;
  const currentUserId = req.firebaseUser.uid;
  if (
    typeof otherUserId !== "string" ||
    otherUserId.length === 0 ||
    otherUserId === currentUserId
  ) {
    return res.status(400).json({ error: "User ID မမှန်ကန်ပါ။" });
  }

  try {
    const refs = getFriendRefs(currentUserId, otherUserId);
    const [friendship, request] = await Promise.all([
      refs.friendship.get(),
      refs.request.get(),
    ]);
    if (friendship.exists) return res.json({ status: "friends" });
    const requestData = request.data();
    if (!requestData) return res.json({ status: "none" });
    return res.json({
      status: requestData.requesterId === currentUserId
        ? "outgoing"
        : "incoming",
    });
  } catch (error) {
    console.error("Friend status load failed:", error);
    return res.status(500).json({ error: "မိတ်ဆွေအခြေအနေ ဖတ်မရပါ။" });
  }
});

app.post("/api/friends/request", requireFirebaseUser, async (req, res) => {
  const currentUserId = req.firebaseUser.uid;
  const otherUserId = req.body?.userId;
  if (
    typeof otherUserId !== "string" ||
    otherUserId.length === 0 ||
    otherUserId === currentUserId
  ) {
    return res.status(400).json({ error: "User ID မမှန်ကန်ပါ။" });
  }

  try {
    const profile = await firebaseDb
      .collection("publicProfiles")
      .doc(otherUserId)
      .get();
    if (!profile.exists) {
      return res.status(404).json({ error: "အကောင့်ကို မတွေ့ပါ။" });
    }

    const refs = getFriendRefs(currentUserId, otherUserId);
    const status = await firebaseDb.runTransaction(async (transaction) => {
      const [friendship, request] = await Promise.all([
        transaction.get(refs.friendship),
        transaction.get(refs.request),
      ]);
      if (friendship.exists) return "friends";
      const existing = request.data();
      if (existing) {
        return existing.requesterId === currentUserId
          ? "outgoing"
          : "incoming";
      }
      transaction.create(refs.request, {
        requesterId: currentUserId,
        recipientId: otherUserId,
        createdAt: FieldValue.serverTimestamp(),
      });
      return "outgoing";
    });
    return res.json({ status });
  } catch (error) {
    console.error("Friend request creation failed:", error);
    return res.status(500).json({ error: "မိတ်ဆွေတောင်းဆိုမှု မပို့နိုင်ပါ။" });
  }
});

app.post("/api/friends/respond", requireFirebaseUser, async (req, res) => {
  const currentUserId = req.firebaseUser.uid;
  const otherUserId = req.body?.userId;
  const action = req.body?.action;
  if (
    typeof otherUserId !== "string" ||
    otherUserId.length === 0 ||
    otherUserId === currentUserId ||
    !["accept", "decline", "cancel"].includes(action)
  ) {
    return res.status(400).json({ error: "Friend request အချက်အလက် မမှန်ကန်ပါ။" });
  }

  try {
    const refs = getFriendRefs(currentUserId, otherUserId);
    const result = await firebaseDb.runTransaction(async (transaction) => {
      const [request, friendship] = await Promise.all([
        transaction.get(refs.request),
        transaction.get(refs.friendship),
      ]);
      const requestData = request.data();
      if (!requestData) {
        return action === "accept" && friendship.exists
          ? "friends"
          : "missing";
      }
      const isRecipient = requestData.recipientId === currentUserId;
      const isRequester = requestData.requesterId === currentUserId;
      if (
        ((action === "accept" || action === "decline") && !isRecipient) ||
        (action === "cancel" && !isRequester)
      ) {
        return "forbidden";
      }
      if (action === "accept") {
        if (!friendship.exists) {
          transaction.create(refs.friendship, {
            memberIds: [currentUserId, otherUserId].sort(),
            createdAt: FieldValue.serverTimestamp(),
          });
        }
        transaction.delete(refs.request);
        return "friends";
      }
      transaction.delete(refs.request);
      return "none";
    });
    if (result === "missing") {
      return res.status(404).json({ error: "Friend request မရှိတော့ပါ။" });
    }
    if (result === "forbidden") {
      return res.status(403).json({ error: "ဤတောင်းဆိုမှုကို လုပ်ခွင့်မရှိပါ။" });
    }
    return res.json({ status: result });
  } catch (error) {
    console.error("Friend request response failed:", error);
    return res.status(500).json({ error: "Friend request ကို မလုပ်ဆောင်နိုင်ပါ။" });
  }
});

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

app.put(
  "/api/storage/upload",
  requireFirebaseUser,
  express.raw({ type: "*/*", limit: "250mb" }),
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
          return res.status(503).json({
            error: "R2 ချိတ်မရပါ။ Render မှ SUPABASE_URL နှင့် SUPABASE_SECRET_KEY ကို စစ်ပါ။",
          });
        }
        const supabaseResponse = await fetch(
          `${supabaseUrl}/storage/v1/object/avatars/${encodedKey}`,
          {
            method: "POST",
            headers: {
              Authorization: `Bearer ${supabaseSecretKey}`,
              apikey: supabaseSecretKey,
              "Content-Type": contentType,
              
              "Cache-Control": "public, max-age=31536000, immutable",
              "x-upsert": " true",
            },
            body: req.body,
          },
        );
        if (!supabaseResponse.ok) {
          const details = await supabaseResponse.text();
          console.error("Supabase upload failed:", details);
          return res.status(502).json({
            error: `Supabase ဖိုင်တင်မရပါ (${supabaseResponse.status})။ Bucket access ကို စစ်ပါ။`,
          });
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
