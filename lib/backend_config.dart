const String backendBaseUrl = String.fromEnvironment(
  'SUKACHAT_BACKEND_URL',
  defaultValue: 'https://sukachat-backend.onrender.com',
);

const String aiChatApiUrl = '$backendBaseUrl/api/ai-chat';
