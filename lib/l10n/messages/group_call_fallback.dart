// English fallback pending translation for the new group-call controls.
const groupCallFallbackMessages = <String, String>{
  "groupCallVideoChat": "Video chat",
  "groupCallLive": "Live stream",
  "groupCallIdentity": "Join as",
  "groupCallSelf": "You",
  "groupCallTitle": "Title",
  "groupCallSchedule": "Schedule",
  "groupCallExternal": "Stream with other software",
  "groupCallServer": "RTMP server",
  "groupCallKey": "Stream key",
  "groupCallResetKey": "Reset stream key",
  "groupCallResetKeyBody":
      "The current publisher will lose access. Reset the key?",
  "groupCallNotify": "Notify when started",
  "groupCallManualStart": "An administrator must start the scheduled call.",
  "groupCallNoActive": "No active video chat",
  "groupCallStart": "Start",
  "groupCallJoin": "Join",
  "groupCallCancel": "Cancel",
  "groupCallContinue": "Continue",
  "groupCallWaiting": "Waiting for video",
  "groupCallParticipant": "Participant",
  "groupCallParticipants": "Participants",
  "groupCallShowParticipants": "Show participants",
  "groupCallHideParticipants": "Hide participants",
  "groupCallMinimize": "Minimize call",
  "groupCallJoinMutedHint": "You will join muted with your camera off.",
  "groupCallViewerHint":
      "You will join as a viewer. Your microphone and camera stay off.",
  "groupCallPublisherHint":
      "You will manage this stream. Your microphone and camera start off.",
  "groupCallLocalPreview": "Your camera",
  "groupCallLocalScreenPreview": "Your screen",
  "groupCallInvite": "Invite participants",
  "groupCallCopyLink": "Copy invite link",
  "groupCallEndAll": "End for everyone",
  "groupCallEndAllBody": "End this session for all participants?",
  "groupCallMuteNew": "Mute new participants",
  "groupCallMute": "Mute",
  "groupCallUnmute": "Unmute",
  "groupCallAllowSpeak": "Allow to speak",
  "groupCallVolume": "Volume",
  "groupCallMore": "Load more",
  "groupCallRaiseHand": "Raise hand",
  "groupCallLowerHand": "Lower hand",
  "groupCallCamera": "Camera",
  "groupCallScreenReplacesCamera":
      "Screen sharing replaces your camera. Stopping sharing keeps the camera off.",
  "groupCallMessageRecordingBlocked":
      "Leave the current call or live stream before recording a message.",
  "groupCallRecordingPreview": "Unsent voice recording · {duration}",
  "groupCallSendRecording": "Send recording",
  "groupCallPreviewRecording": "Preview recording",
  "groupCallManage": "Call options",
  "groupCallProcessing": "Working…",
  "groupCallVideoSource": "Video source",
  "groupCallShare": "Share",
  "groupCallNoScreenSources": "No screens or windows available",
  "groupCallPreviewUnavailable": "Preview unavailable",
  "groupCallError_screen_initialization":
      "Unable to initialize screen sharing. Rejoin the call and try again.",
  "groupCallError_screen_server":
      "The server could not start screen sharing. Please try again.",
  "groupCallError_screen_connection":
      "Unable to connect screen sharing. Please try again.",
  "groupCallError_screen_capture":
      "Unable to capture the selected screen or window. Check Screen Recording permission and select again.",
  "groupCallError_media_operation_failed":
      "Unable to change the media setting. Please try again.",
  "groupCallScreen": "Share screen",
  "groupCallSpeaker": "Audio output",
  "groupCallLeave": "Leave",
  "groupCallLeaveTitle": "Leave this session?",
  "groupCallLeaveBody":
      "You can leave and let others continue, or end it for everyone.",
  "groupCallLeaveOnly": "Leave only",
  "groupCallRecord": "Recording",
  "groupCallRecordAudio": "Audio only",
  "groupCallRecordLandscape": "Landscape video",
  "groupCallRecordPortrait": "Portrait video",
  "groupCallRecording": "Recording in progress",
  "groupCallRecordingSaved": "The recording will be sent to Saved Messages.",
  "groupCallActiveBanner": "Video chat / live stream — open",
  "groupCallReplaceTitle": "Another call is active",
  "groupCallReplaceBody": "Leave the current call before continuing?",
  "groupCallError_media_unavailable": "The call media engine is unavailable.",
  "groupCallError_feature_disabled":
      "Video chats and live streams are disabled in this build.",
  "groupCallError_media_component_missing":
      "The call media component is missing or does not support this architecture.",
  "groupCallError_media_initialization_failed":
      "The call media component could not initialize. Restart the app and retry.",
  "groupCallError_signaling_failed":
      "Call negotiation could not be delivered. Please retry.",
  "groupCallError_native_parameters_failed":
      "The call connection parameters are invalid. Please update the app and retry.",
  "groupCallError_connection_timeout":
      "The media connection timed out. Please retry.",
  "groupCallError_release_failed":
      "Call resources could not be released. Retry leaving or restart the app.",
  "groupCallError_connection_failed": "Unable to connect. Please try again.",
  "groupCallError_call_in_progress": "Leave the current call first.",
  "groupCallError_call_not_active": "The call is scheduled or has ended.",
  "groupCallError_admin_required": "Administrator permission is required.",
  "groupCallError_schedule_invalid":
      "Choose a time between 10 seconds and 8 days from now.",
  "groupCallError_raise_hand":
      "Raise your hand to request permission to speak.",
  "groupCallError_video_unavailable":
      "The server does not allow video right now.",
  "groupCallError_microphone_denied": "Microphone permission was denied.",
  "groupCallError_camera_denied": "Camera permission was denied.",
  "groupCallError_stream_waiting": "Waiting for the broadcast to resume.",
  "groupCallPhase_preparing": "Preparing",
  "groupCallPhase_joining": "Joining",
  "groupCallPhase_connected": "Connected",
  "groupCallPhase_reconnecting": "Reconnecting",
  "groupCallPhase_leaving": "Leaving",
  "groupCallPhase_failed": "Connection failed",
  "groupCallPhase_ended": "Ended",
  "groupCallPhase_idle": "Ready",
  "groupCallSearchMembers": "Search members",
};
