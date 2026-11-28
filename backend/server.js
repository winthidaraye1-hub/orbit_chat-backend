import express from "express";
import cors from "cors";
import dotenv from "dotenv";
import multer from "multer";
import { createClient } from "@supabase/supabase-js";
import { initializeApp, cert } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { resolve } from "node:path";
import agoraToken from "agora-token";

dotenv.config();

const app = express();
const port = Number(process.env.PORT || 3000);
const avatarBucket = "avatars";

app.use(cors());
app.use(express.json({ limit: "1mb" }));

// A Firebase service-account key is kept on the backend only.
const serviceAccount = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
initializeApp({ credential: cert(serviceAccount) });
const firebaseAuth = getAuth();
const firebaseDb = getFirestore();
const { RtcRole, RtcTokenBuilder } = agoraToken;

// A Supabase secret key bypasses Storage RLS. This server validates the
// Firebase ID token first, then limits the upload path to that Firebase UID.
const supabaseUrl = process.env.SUPABASE_URL;
const supabaseSecretKey =
  process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!supabaseUrl || !supabaseSecretKey) {
  throw new Error("SUPABASE_URL နှင့် SUPABASE_SECRET_KEY ကို backend/.env ထဲထည့်ပါ။");
}
const supabase = createClient(supabaseUrl, supabaseSecretKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

const allowedImageTypes = new Map([
  ["image/jpeg", "jpg"],
  ["image/png", "png"],
  ["image/webp", "webp"],
]);
const imageUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 5 * 1024 * 1024 },
  fileFilter: (_req, file, callback) => {
    if (allowedImageTypes.has(file.mimetype)) {
      callback(null, true);
      return;
    }
    callback(new Error("JPEG, PNG သို့မဟုတ် WebP ပုံဖိုင်ကိုသာ ရွေးပါ။"));
  },
});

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

// The signed-in Firebase user's avatar is uploaded under that user's UID.
app.post(
  "/api/upload-avatar",
  requireFirebaseUser,
  imageUpload.single("image"),
  async (req, res) => {
    if (!req.file) {
      return res.status(400).json({ error: "တင်မည့်ဓာတ်ပုံကို ရွေးချယ်ပါ။" });
    }

    try {
      const uid = req.firebaseUser.uid;
      const extension = allowedImageTypes.get(req.file.mimetype);
      const storagePath = `${uid}/avatar-${Date.now()}.${extension}`;
      const { error: uploadError } = await supabase.storage
        .from(avatarBucket)
        .upload(storagePath, req.file.buffer, {
          contentType: req.file.mimetype,
          cacheControl: "3600",
          upsert: false,
        });

      if (uploadError) throw uploadError;

      const { data } = supabase.storage
        .from(avatarBucket)
        .getPublicUrl(storagePath);
      return res.json({ photoUrl: data.publicUrl });
    } catch (error) {
      console.error("Supabase avatar upload failed:", error);
      return res.status(502).json({ error: "Supabase Storage သို့ ပုံတင်မရပါ။" });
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

app.use((error, _req, res, _next) => {
  if (error instanceof multer.MulterError && error.code === "LIMIT_FILE_SIZE") {
    return res.status(413).json({ error: "ဓာတ်ပုံအရွယ်အစား ၅ MB ထက် မကျော်ရပါ။" });
  }
  if (error.message === "JPEG, PNG သို့မဟုတ် WebP ပုံဖိုင်ကိုသာ ရွေးပါ။") {
    return res.status(400).json({ error: error.message });
  }
  console.error("Request error:", error);
  return res.status(500).json({ error: "Backend server အမှားဖြစ်နေပါသည်။" });
});
app.get("/api/health", (_req, res) => {
  res.json({ ok: true });
});


app.listen(port, "0.0.0.0", () => {
  console.log(`SukaChat backend running at http://localhost:${port}`);
});
