// ဖုန်းအစစ်နဲ့ စမ်းသပ်မယ်ဆိုရင် ကွန်ပျူတာမှာ `ipconfig` ကို run လုပ်ပြီး
// Wi-Fi အပိုင်းရှိ IPv4 Address ကို ဒီနေရာမှာ ထည့်ပါ။
// Android Emulator အတွက် http://10.0.2.2:3000 ကို သုံးပါ။
// အများပြည်သူသုံး app အတွက် HTTPS server address ကို သုံးပါ။
const String backendBaseUrl = 'http://192.168.100.1:3000';

const String aiChatApiUrl = '$backendBaseUrl/api/ai-chat';
const String avatarUploadApiUrl = '$backendBaseUrl/api/upload-avatar';
