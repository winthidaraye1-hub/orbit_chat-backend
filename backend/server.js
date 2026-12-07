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
  ["product", imageTypes], // 🟢 ပစ္စည်းပုံအတွက် အသစ်ထည့်ထားသည်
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

function getBlockRef(blockerUid, blockedUid) {
  const blockId = `${blockerUid.length}:${blockerUid}${blockedUid.length}:${blockedUid}`;
  return firebaseDb.collection("userBlocks").doc(blockId);
}

async function getBlockState(firstUid, secondUid) {
  const [firstBlocksSecond, secondBlocksFirst] = await Promise.all([
    getBlockRef(firstUid, secondUid).get(),
    getBlockRef(secondUid, firstUid).get(),
  ]);
  return {
    blockedByMe: firstBlocksSecond.exists,
    blockedMe: secondBlocksFirst.exists,
  };
}

// ==========================================
// 🟢 PRODUCTS API (အသစ်ထည့်သွင်းထားသည်)
// ==========================================
app.get("/api/products", async (req, res) => {
  try {
    const snapshot = await firebaseDb.collection("products").orderBy("createdAt", "desc").limit(100).get();
    const products = snapshot.docs.map(doc => ({
      id: doc.id,
      ...doc.data()
    }));
    return res.json(products);
  } catch (error) {
    console.error("Products fetch failed:", error);
    return res.status(500).json({ error: "ပစ္စည်းစာရင်း ဖတ်မရပါ။" });
  }
});

app.post("/api/products", requireFirebaseUser, async (req, res) => {
  const uid = req.firebaseUser.uid;
  const { name, price, description, category, image, sellerName } = req.body || {};

  if (!name || typeof name !== 'string' || name.trim().length === 0) {
    return res.status(400).json({ error: "ပစ္စည်းအမည် မမှန်ကန်ပါ။" });
  }
  if (typeof price !== 'number' || price < 0) {
    return res.status(400).json({ error: "ဈေးနှုန်း မမှန်ကန်ပါ။" });
  }

  try {
    const productRef = firebaseDb.collection("products").doc();
    await productRef.set({
      name: name.trim(),
      price: price,
      description: description || "",
      category: category || "အခြား",
      image: image || "",
      sellerId: uid,
      sellerName: sellerName || "အမည်မသိ",
      createdAt: FieldValue.serverTimestamp(),
    });
    return res.json({ message: "အောင်မြင်ပါသည်", productId: productRef.id });
  } catch (error) {
    console.error("Product creation failed:", error);
    return res.status(500).json({ error: "ပစ္စည်းတင်၍ မရပါ။" });
  }
});

// ==========================================
// EXISTING APIs (Blocks, Friends, Posts, Chats, etc.)
// ==========================================
app.get("/api/blocks", requireFirebaseUser, async (req, res) => {
  const userId = req.firebaseUser.uid;
  try {
    const [blocked, blockedBy] = await Promise.all([
      firebaseDb.collection("userBlocks")
        .where("blockerId", "==", userId)
        .limit(200)
        .get(),
      firebaseDb.collection("userBlocks")
        .where("blockedId", "==", userId)
        .limit(200)
        .get(),
    ]);
    return res.json({
      blocked: blocked.docs
        .map((doc) => doc.data().blockedId)
        .filter((id) => typeof id === "string" && id.length > 0),
      blockedBy: blockedBy.docs
        .map((doc) => doc.data().blockerId)
        .filter((id) => typeof id === "string" && id.length > 0),
    });
  } catch (error) {
    console.error("Blocked users load failed:", error);
    return res.status(500).json({ error: "Block စာရင်း ဖတ်မရပါ။" });
  }
});

app.get("/api/blocks/status", requireFirebaseUser, async (req, res) => {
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
    return res.json(await getBlockState(currentUserId, otherUserId));
  } catch (error) {
    console.error("Block status load failed:", error);
    return res.status(500).json({ error: "Block အခြေအနေ ဖတ်မရပါ။" });
  }
});

app.post("/api/blocks", requireFirebaseUser, async (req, res) => {
  const currentUserId = req.firebaseUser.uid;
  const otherUserId = req.body?.userId;
  const action = req.body?.action;
  if (
    typeof otherUserId !== "string" ||
    otherUserId.length === 0 ||
    otherUserId === currentUserId ||
    !["block", "unblock"].includes(action)
  ) {
    return res.status(400).json({ error: "Block အချက်အလက် မမှန်ကန်ပါ။" });
  }

  try {
    if (action === "block") {
      const profile = await firebaseDb
        .collection("publicProfiles")
        .doc(otherUserId)
        .get();
      if (!profile.exists) {
        return res.status(404).json({ error: "အကောင့်ကို မတွေ့ပါ။" });
      }
    }

    const blockRef = getBlockRef(currentUserId, otherUserId);
    const { friendship, request } = getFriendRefs(currentUserId, otherUserId);
    await firebaseDb.runTransaction(async (transaction) => {
      if (action === "unblock") {
        transaction.delete(blockRef);
        return;
      }
      const [existingBlock, existingFriendship, existingRequest] =
        await Promise.all([
          transaction.get(blockRef),
          transaction.get(friendship),
          transaction.get(request),
        ]);
      if (!existingBlock.exists) {
        transaction.create(blockRef, {
          blockerId: currentUserId,
          blockedId: otherUserId,
          createdAt: FieldValue.serverTimestamp(),
        });
      }
      if (existingFriendship.exists) transaction.delete(friendship);
      if (existingRequest.exists) transaction.delete(request);
    });
    return res.json({ status: action === "block" ? "blocked" : "unblocked" });
  } catch (error) {
    console.error("Block update failed:", error);
    return res.status(500).json({ error: "Block အခြေအနေ သိမ်းမရပါ။" });
  }
});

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
    const [friendship, request, blockState] = await Promise.all([
      refs.friendship.get(),
      refs.request.get(),
      getBlockState(currentUserId, otherUserId),
    ]);
    if (blockState.blockedByMe || blockState.blockedMe) {
      return res.json({ status: "blocked" });
    }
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
    const blockRefs = [
      getBlockRef(currentUserId, otherUserId),
      getBlockRef(otherUserId, currentUserId),
    ];
    const status = await firebaseDb.runTransaction(async (transaction) => {
      const [friendship, request, ...blocks] = await Promise.all([
        transaction.get(refs.friendship),
        transaction.get(refs.request),
        ...blockRefs.map((ref) => transaction.get(ref)),
      ]);
      if (blocks.some((block) => block.exists)) return "blocked";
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
    if (status === "blocked") {
      return res.status(403).json({
        error: "Block လုပ်ထားသော အကောင့်ထံ friend request မပို့နိုင်ပါ။",
      });
    }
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
    const blockRefs = [
      getBlockRef(currentUserId, otherUserId),
      getBlockRef(otherUserId, currentUserId),
    ];
    const result = await firebaseDb.runTransaction(async (transaction) => {
      const [request, friendship, ...blocks] = await Promise.all([
        transaction.get(refs.request),
        transaction.get(refs.friendship),
        ...blockRefs.map((ref) => transaction.get(ref)),
      ]);
      if (blocks.some((block) => block.exists)) return "blocked";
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
    if (result === "blocked") {
      return res.status(403).json({ error: "Block လုပ်ထားသော အကောင့်ဖြစ်သည်။" });
    }
    return res.json({ status: result });
  } catch (error) {
    console.error("Friend request response failed:", error);
    return res.status(500).json({ error: "Friend request ကို မလုပ်ဆောင်နိုင်ပါ။" });
  }
});

app.post("/api/profile/media", requireFirebaseUser, async (req, res) => {
  const uid = req.firebaseUser.uid;
  const { field, publicUrl } = req.body || {};
  const category = field === "photoUrl" ? "avatar" :
    field === "bannerUrl" ? "banner" : null;
  if (
    !category ||
    typeof publicUrl !== "string" ||
    !publicUrl.startsWith("https://") ||
    !publicUrl.includes(`/users/${uid}/${category}/`)
  ) {
    return res.status(400).json({ error: "Profile ပုံအချက်အလက် မမှန်ကန်ပါ။" });
  }

  try {
    await Promise.all([
      firebaseDb.collection("users").doc(uid).set({ [field]: publicUrl }, { merge: true }),
      firebaseDb.collection("publicProfiles").doc(uid).set({ [field]: publicUrl }, { merge: true }),
    ]);
    return res.json({ status: "updated" });
  } catch (error) {
    console.error("Profile media update failed:", error);
    return res.status(500).json({ error: "Profile ပုံ သိမ်းမရပါ။" });
  }
});

app.post("/api/posts/:postId/delete", requireFirebaseUser, async (req, res) => {
  const postId = req.params.postId;
  if (!postId) {
    return res.status(400).json({ error: "Post ID မမှန်ကန်ပါ။" });
  }

  try {
    const postRef = firebaseDb.collection("announcements").doc(postId);
    const postSnapshot = await postRef.get();
    if (!postSnapshot.exists) {
      return res.status(404).json({ error: "Post ကို မတွေ့ပါ။" });
    }
    if (postSnapshot.data()?.authorId !== req.firebaseUser.uid) {
      return res.status(403).json({ error: "ဤ Post ကို ဖျက်ခွင့်မရှိပါ။" });
    }

    await firebaseDb.recursiveDelete(postRef);
    return res.json({ status: "deleted" });
  } catch (error) {
    console.error("Post deletion failed:", error);
    return res.status(500).json({ error: "Post ဖျက်မရပါ။" });
  }
});

app.post("/api/chats/open", requireFirebaseUser, async (req, res) => {
  const currentUid = req.firebaseUser.uid;
  const otherUid = req.body?.otherUid;
  if (
    typeof otherUid !== "string" ||
    otherUid.length === 0 ||
    otherUid === currentUid
  ) {
    return res.status(400).json({ error: "Chat အကောင့်အချက်အလက် မမှန်ကန်ပါ။" });
  }

  try {
    const [profile, blockState] = await Promise.all([
      firebaseDb.collection("publicProfiles").doc(otherUid).get(),
      getBlockState(currentUid, otherUid),
    ]);
    if (!profile.exists) {
      return res.status(404).json({ error: "အကောင့်ကို မတွေ့ပါ။" });
    }
    if (blockState.blockedByMe || blockState.blockedMe) {
      return res.status(403).json({ error: "Block လုပ်ထားသော အကောင့်နှင့် chat မလုပ်နိုင်ပါ။" });
    }

    const participantIds = [currentUid, otherUid].sort();
    const source = `${participantIds[0].length}:${participantIds[0]}${participantIds[1].length}:${participantIds[1]}`;
    const chatId = Buffer.from(source).toString("base64url");
    const chatRef = firebaseDb.collection("chats").doc(chatId);
    await firebaseDb.runTransaction(async (transaction) => {
      const existing = await transaction.get(chatRef);
      if (existing.exists) {
        const participants = existing.data()?.participantIds;
        if (
          !Array.isArray(participants) ||
          !participants.includes(currentUid) ||
          !participants.includes(otherUid)
        ) {
          throw new Error("Chat participant စာရင်း မမှန်ကန်ပါ။");
        }
        return;
      }
      transaction.create(chatRef, {
        participantIds,
        createdAt: FieldValue.serverTimestamp(),
      });
    });
    return res.json({ chatId });
  } catch (error) {
    console.error("Chat open failed:", error);
    return res.status(500).json({ error: "Chat ဖွင့်မရပါ။" });
  }
});

app.post("/api/groups/community", requireFirebaseUser, async (req, res) => {
  const uid = req.firebaseUser.uid;
  const name = typeof req.body?.name === "string" ? req.body.name.trim() : "";
  const bannerUrl = typeof req.body?.bannerUrl === "string"
    ? req.body.bannerUrl.trim()
    : "";

  if (name.length === 0 || name.length > 60) {
    return res.status(400).json({ error: "Group အမည် မမှန်ကန်ပါ။" });
  }
  if (
    bannerUrl &&
    (!bannerUrl.startsWith("https://") ||
      !bannerUrl.includes(`/users/${uid}/banner/`))
  ) {
    return res.status(400).json({ error: "Group banner ပုံ မမှန်ကန်ပါ။" });
  }

  try {
    const groupRef = firebaseDb.collection("communityGroups").doc();
    await groupRef.set({
      name,
      bannerUrl: bannerUrl || null,
      adminId: uid,
      memberIds: [uid],
      createdAt: FieldValue.serverTimestamp(),
    });
    return res.json({ groupId: groupRef.id });
  } catch (error) {
    console.error("Community group creation failed:", error);
    return res.status(500).json({ error: "Group ဖွဲ့မရပါ။" });
  }
});

app.post("/api/chats/group", requireFirebaseUser, async (req, res) => {
  const currentUid = req.firebaseUser.uid;
  const name = typeof req.body?.name === "string" ? req.body.name.trim() : "";
  const requestedMemberIds = req.body?.memberIds;
  if (
    name.length === 0 ||
    name.length > 60 ||
    !Array.isArray(requestedMemberIds) ||
    requestedMemberIds.length === 0 ||
    requestedMemberIds.length > 49 ||
    requestedMemberIds.some((uid) =>
      typeof uid !== "string" || uid.length === 0 || uid === currentUid
    )
  ) {
    return res.status(400).json({ error: "Group အချက်အလက် မမှန်ကန်ပါ။" });
  }

  const memberIds = [...new Set(requestedMemberIds)];
  if (memberIds.length !== requestedMemberIds.length) {
    return res.status(400).json({ error: "Group အဖွဲ့ဝင် ထပ်နေပါသည်။" });
  }

  try {
    const profiles = await Promise.all(
      memberIds.map((uid) =>
        firebaseDb.collection("publicProfiles").doc(uid).get()
      ),
    );
    if (profiles.some((profile) => !profile.exists)) {
      return res.status(404).json({ error: "အဖွဲ့ဝင်အကောင့်ကို မတွေ့ပါ။" });
    }

    const friendshipRefs = memberIds.map((uid) =>
      getFriendRefs(currentUid, uid).friendship
    );
    const outgoingBlockRefs = memberIds.map((uid) =>
      getBlockRef(currentUid, uid)
    );
    const incomingBlockRefs = memberIds.map((uid) =>
      getBlockRef(uid, currentUid)
    );
    const chatRef = firebaseDb.collection("chats").doc();
    const participants = [currentUid, ...memberIds].sort();
    const result = await firebaseDb.runTransaction(async (transaction) => {
      const refs = [
        ...friendshipRefs,
        ...outgoingBlockRefs,
        ...incomingBlockRefs,
      ];
      const snapshots = await Promise.all(
        refs.map((ref) => transaction.get(ref))
      );
      if (snapshots.slice(0, memberIds.length).some((snapshot, index) => {
        const friendship = snapshot.data()?.memberIds;
        return !snapshot.exists ||
          !Array.isArray(friendship) ||
          !friendship.includes(currentUid) ||
          !friendship.includes(memberIds[index]);
      })) {
        return "not-friends";
      }
      if (snapshots.slice(memberIds.length).some((snapshot) => snapshot.exists)) {
        return "blocked";
      }
      transaction.create(chatRef, {
        type: "group",
        groupName: name,
        createdBy: currentUid,
        participantIds: participants,
        createdAt: FieldValue.serverTimestamp(),
        lastMessage: "Group created",
        lastSenderId: currentUid,
        lastMessageAt: FieldValue.serverTimestamp(),
      });
      return "created";
    });

    if (result === "not-friends") {
      return res.status(403).json({ error: "Group ထဲထည့်မည့်သူများသည် မိတ်ဆွေဖြစ်ရပါမည်။" });
    }
    if (result === "blocked") {
      return res.status(403).json({ error: "Block လုပ်ထားသော အကောင့်ကို Group ထဲထည့်၍ မရပါ။" });
    }
    return res.json({ chatId: chatRef.id });
  } catch (error) {
    console.error("Group chat creation failed:", error);
    return res.status(500).json({ error: "Group ဖွဲ့မရပါ။" });
  }
});

app.get("/api/chats/:chatId/status", requireFirebaseUser, async (req, res) => {
  try {
    const chatSnapshot = await firebaseDb
      .collection("chats")
      .doc(req.params.chatId)
      .get();
    const chat = chatSnapshot.data();
    const currentUid = req.firebaseUser.uid;
    if (!chatSnapshot.exists || !chat?.participantIds?.includes(currentUid)) {
      return res.status(403).json({ error: "ဤ chat ကို အသုံးပြုခွင့် မရှိပါ။" });
    }
    if (chat.type === "group") return res.json({ blocked: false });
    const otherUid = chat.participantIds.find((uid) => uid !== currentUid);
    if (!otherUid) {
      return res.status(403).json({ error: "Chat participant မမှန်ကန်ပါ။" });
    }
    const blockState = await getBlockState(currentUid, otherUid);
    return res.json({
      blocked: blockState.blockedByMe || blockState.blockedMe,
    });
  } catch (error) {
    console.error("Chat status load failed:", error);
    return res.status(500).json({ error: "Chat အခြေအနေ ဖတ်မရပါ။" });
  }
});

app.post("/api/chats/:chatId/messages", requireFirebaseUser, async (req, res) => {
  const currentUid = req.firebaseUser.uid;
  const { text, mediaUrl, mediaType, replyToId, replyToText } = req.body || {};
  const cleanText = typeof text === "string" ? text.trim() : "";
  const hasMedia = typeof mediaUrl === "string" && mediaUrl.length > 0;
  if (
    (cleanText.length === 0 && !hasMedia) ||
    cleanText.length > 4000 ||
    (hasMedia && !["image", "video", "audio"].includes(mediaType))
  ) {
    return res.status(400).json({ error: "မက်ဆေ့ချ် အချက်အလက် မမှန်ကန်ပါ။" });
  }

  try {
    const chatRef = firebaseDb.collection("chats").doc(req.params.chatId);
    const messageRef = chatRef.collection("messages").doc();
    const senderProfile = await firebaseDb
      .collection("publicProfiles")
      .doc(currentUid)
      .get();
    const senderName = senderProfile.data()?.displayName || "BoAungDin user";
    const lastMessage = hasMedia
      ? mediaType === "image" ? "📷 ဓာတ်ပုံ" :
        mediaType === "video" ? "🎥 ဗီဒီယို" : "🎤 အသံဖိုင်"
      : cleanText;
    const result = await firebaseDb.runTransaction(async (transaction) => {
      const chatSnapshot = await transaction.get(chatRef);
      const chat = chatSnapshot.data();
      if (!chatSnapshot.exists || !chat?.participantIds?.includes(currentUid)) {
        return "forbidden";
      }
      if (chat.type === "group" && chat.participantIds.length < 3) {
        return "forbidden";
      }
      const otherUid = chat.participantIds.find((uid) => uid !== currentUid);
      if (chat.type !== "group") {
        if (chat.participantIds.length !== 2 || !otherUid) return "forbidden";
        const [actualBlockByMe, actualBlockMe] = await Promise.all([
          transaction.get(getBlockRef(currentUid, otherUid)),
          transaction.get(getBlockRef(otherUid, currentUid)),
        ]);
        if (actualBlockByMe.exists || actualBlockMe.exists) return "blocked";
      }

      transaction.create(messageRef, {
        senderId: currentUid,
        senderName,
        text: cleanText,
        ...(hasMedia ? { mediaUrl, mediaType } : {}),
        seen: false,
        createdAt: FieldValue.serverTimestamp(),
        ...(typeof replyToId === "string" ? { replyToId: replyToId.slice(0, 200) } : {}),
        ...(typeof replyToText === "string" ? { replyToText: replyToText.slice(0, 500) } : {}),
      });
      transaction.update(chatRef, {
        lastMessage,
        lastSenderId: currentUid,
        lastMessageAt: FieldValue.serverTimestamp(),
      });
      return "sent";
    });
    if (result === "forbidden") {
      return res.status(403).json({ error: "ဤ chat ကို အသုံးပြုခွင့် မရှိပါ။" });
    }
    if (result === "blocked") {
      return res.status(403).json({ error: "Block လုပ်ထားသော အကောင့်ထံ စာပို့၍ မရပါ။" });
    }
    return res.json({ status: "sent", messageId: messageRef.id });
  } catch (error) {
    console.error("Chat message send failed:", error);
    return res.status(500).json({ error: "စာပို့မရပါ။" });
  }
});

app.post("/api/chats/:chatId/seen", requireFirebaseUser, async (req, res) => {
  const messageIds = req.body?.messageIds;
  if (
    !Array.isArray(messageIds) ||
    messageIds.length === 0 ||
    messageIds.length > 450 ||
    messageIds.some((id) =>
      typeof id !== "string" ||
      id.length === 0 ||
      id.length > 1500 ||
      id.includes("/")
    )
  ) {
    return res.status(400).json({ error: "စာဖတ်ပြီးကြောင်း အချက်အလက် မမှန်ကန်ပါ။" });
  }

  const uniqueMessageIds = [...new Set(messageIds)];
  try {
    const chatRef = firebaseDb.collection("chats").doc(req.params.chatId);
    const chatSnapshot = await chatRef.get();
    const chat = chatSnapshot.data();
    const currentUid = req.firebaseUser.uid;
    if (
      !chatSnapshot.exists ||
      !Array.isArray(chat?.participantIds) ||
      !chat.participantIds.includes(currentUid)
    ) {
      return res.status(403).json({ error: "ဤ chat ကို အသုံးပြုခွင့် မရှိပါ။" });
    }

    const messageRefs = uniqueMessageIds.map((id) =>
      chatRef.collection("messages").doc(id)
    );
    const messageSnapshots = await firebaseDb.getAll(...messageRefs);
    const batch = firebaseDb.batch();
    let updatedCount = 0;
    for (const messageSnapshot of messageSnapshots) {
      const message = messageSnapshot.data();
      if (
        messageSnapshot.exists &&
        message?.senderId !== currentUid &&
        message?.seen !== true
      ) {
        batch.update(messageSnapshot.ref, { seen: true });
        updatedCount++;
      }
    }
    if (updatedCount > 0) await batch.commit();
    return res.json({ status: "seen", updatedCount });
  } catch (error) {
    console.error("Chat read receipt update failed:", error);
    return res.status(500).json({ error: "Seen အခြေအနေ သိမ်းမရပါ။" });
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
    const otherUid = chat.participantIds.find(
      (participantId) => participantId !== req.firebaseUser.uid,
    );
    if (!otherUid) {
      return res.status(403).json({ error: "ဤ call ကို ဝင်ခွင့်မရှိပါ။" });
    }
    const blockState = await getBlockState(req.firebaseUser.uid, otherUid);
    if (blockState.blockedByMe || blockState.blockedMe) {
      return res.status(403).json({ error: "Block လုပ်ထားသော အကောင့်နှင့် call မလုပ်နိုင်ပါ။" });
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


// Product image upload via Render. The mobile app sends raw image bytes to
// this endpoint; Render uploads them to R2. This avoids direct phone -> R2 TLS.
app.put(
  "/api/storage/upload-product",
  requireFirebaseUser,
  express.raw({
    type: ["image/jpeg", "image/png", "image/webp"],
    limit: "8mb",
  }),
  async (req, res) => {
    const contentType = req.headers["content-type"];
    const filePolicy = uploadPolicies.get("product")?.get(contentType);

    if (!filePolicy) {
      return res.status(400).json({
        error: "JPEG, PNG သို့မဟုတ် WebP ပုံသာ တင်နိုင်ပါသည်။",
      });
    }

    if (!Buffer.isBuffer(req.body) || req.body.length === 0) {
      return res.status(400).json({ error: "ပုံဖိုင် မရရှိပါ။" });
    }

    if (req.body.length > filePolicy.maxBytes) {
      return res.status(413).json({ error: "ပုံအရွယ်အစားသည် 8 MB ထက် မကျော်ရပါ။" });
    }

    try {
      const objectKey =
        `users/${req.firebaseUser.uid}/product/${randomUUID()}.${filePolicy.extension}`;

      await r2.send(new PutObjectCommand({
        Bucket: r2BucketName,
        Key: objectKey,
        Body: req.body,
        ContentType: contentType,
        ContentLength: req.body.length,
        CacheControl: "public, max-age=31536000, immutable",
      }));

      const encodedKey = objectKey.split("/").map(encodeURIComponent).join("/");
      return res.status(201).json({
        publicUrl: `${r2PublicBaseUrl}/${encodedKey}`,
      });
    } catch (error) {
      // Do not log credentials or signed URLs. Error name/message help diagnose
      // Render -> R2 TLS, credentials, bucket, and permission failures.
      console.error("Product R2 upload failed:", {
        name: error?.name,
        message: error?.message,
        code: error?.Code || error?.code,
        requestId: error?.$metadata?.requestId,
        httpStatusCode: error?.$metadata?.httpStatusCode,
      });
      return res.status(502).json({
        error: "Render မှ Cloudflare R2 သို့ ပုံတင်မရပါ။ Backend Logs ကို စစ်ဆေးပါ။",
      });
    }
  },
);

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