// Shared Community Badge studio copy. Locales may override these values while
// retaining complete, user-readable coverage during translation rollout.
const communityPassportV3FallbackMessages = <String, String>{
  "badgeDeviceRegistrationFailed":
      "Device verification could not finish. Check your connection and try again.",
  "badgeDeviceRestricted":
      "Badge generation is restricted on this device. Please contact support.",
  "badgeCommunityImageUpload": "Upload image or icon",
  "badgeCommunityImageReplace": "Replace image",
  "badgeCommunityImageRemove": "Remove image",
  "badgeCommunityImagePreview": "Community reference image",
  "badgeCommunityImageHelp":
      "Optional: add one image or icon (up to 10 MB). AI will use its visual motifs together with your description.",
  "badgeCommunityImageTooLarge": "Choose an image smaller than 10 MB.",
  "badgeCommunityImageInvalid":
      "This image could not be read. Try a PNG, JPG or WebP image.",
  "badgeCommunityImageUnsupported":
      "Image references are temporarily unavailable. Remove the image or try again later.",
  "badgeGrantRevoke": "Withdraw unclaimed award",
  "badgeGrantRevokeConfirm":
      "Withdraw the unclaimed award for {value1}? Accepted badges remain in their collection.",
  "badgePurposeHelp":
      "Start with a purpose or keep creating manually. All template text remains editable.",
  "badgePurposeTagline_founding": "Thank you for being here at the beginning.",
  "badgePurposeTagline_anniversary": "A keepsake of our time together.",
  "badgePurposeTagline_event": "A keepsake of this shared experience.",
  "badgePurposeTagline_contribution":
      "Your contribution makes this community better.",
  "badgePurposeBrief_founding":
      "Create a founding-member emblem for {value1}, with a seed, a spark and a shared journey; a clear silhouette readable at small sizes.",
  "badgePurposeBrief_anniversary":
      "Create an anniversary emblem for {value1}, inspired by growth rings, time and companionship, warm and ceremonial with a clear subject.",
  "badgePurposeBrief_event":
      "Create an event keepsake for {value1}, inspired by gathering, celebration and a shared experience, lively and distinctive.",
  "badgePurposeBrief_contribution":
      "Create a contributor emblem for {value1}, inspired by support, starlight and collaboration, refined and appreciative without verification marks.",
  "badgeCommunityElementsHelp":
      "Describe a community symbol, mascot or visual motif, such as a silver owl and a book. Generation will also use the community name.",
  "badgeDistributionHelp":
      "Open claiming requires community membership. Recipient awards can only be claimed by assigned accounts, after the recipient confirms.",
  "badgeSendConfirm": "Send the claim card and this caption to {value1}?",
  "badgeSendQueued": "Submitted. Check the chat for delivery status.",
  "badgePublicCaption":
      "{value1} has issued “{value2}”. Join the community and claim your numbered badge.",
  "badgeTargetedCaption":
      "{value1} is awarding “{value2}”. Assigned accounts can confirm their award.",
  "badgePersonalCaption":
      "I collected “{value2}” #{value3} from {value1}. View my numbered badge and its community.",
  "badgeGrantHelp":
      "Choose contacts or search usernames, up to 100 per batch. Awards reserve eligibility; they do not equip badges or send private messages automatically.",
  "badgeGrantConfirm": "Assign this award to these {value1} accounts?",
  "badgeGrantSaved": "Recipients saved. Share the claim card with them.",
  "badgeRecipientRequired":
      "This award is for assigned recipients. Your current account is not on the list.",
  "badgeGrantLimit":
      "The recipient count exceeds the supply. Select fewer recipients.",
  "badgeInvalidRecipients": "Choose 1–100 valid recipients per batch.",
  "badgeGrantList": "Recent recipients (up to 100)",
  "badgeSeriesConfirm":
      "Start the next edition with this artwork, theme and purpose, replacing the current draft. Adjust supply and expiry, or generate new artwork.",
  "badgeSeriesReusing": "Using artwork and theme from “{value1}”",
  "badgeSeriesUnavailable":
      "Choose one of your own badges from this community to start the next edition.",
  'communityPassportAiGenerateHelp':
      'One emblem, one mascot and one abstract symbol · Generating or refreshing uses 1 free generation',
  'communityPassportAiRegenerate': 'Generate 3 new concepts',
  'communityPassportAiIdeaKnowledge': 'Knowledge and sharing',
  'communityPassportAiIdeaKnowledgePrompt':
      'A silver owl protects a flame of knowledge in a celestial library, symbolizing curiosity and generous sharing',
  'communityPassportAiCalm': 'Calm',
  'communityPassportAiElegant': 'Elegant',
  'communityPassportAiPlayful': 'Playful',
  'communityPassportAiSolemn': 'Solemn',
  'communityPassportAiFuturistic': 'Futuristic',
  'communityPassportAiNostalgic': 'Nostalgic',
  'communityPassportAiCeramic': 'Ceramic',
  'communityPassportAiJade': 'Jade',
  'communityPassportAiWoodcut': 'Woodcut',
  'communityPassportAiPaperCut': 'Paper cut',
  'communityPassportAiHolographic': 'Holographic',
  'communityPassportAiPixel': 'Pixel',
  'communityPassportAiCyberpunk': 'Cyber city',
  'communityPassportAiRetroWeb': 'Retro web',
  'communityPassportAiOcean': 'Ocean',
  'communityPassportAiAncientMyth': 'Ancient myth',
  'communityPassportAiUrbanNight': 'Urban night',
  'communityPassportAiAcademy': 'Academy library',
  'communityPassportAiSteampunk': 'Steampunk',
  'communityPassportAiDreamscape': 'Dreamscape',
  'communityPassportAiArena': 'Arena',
  'communityPassportAiMore': 'More',
  'communityPassportAiLess': 'Less',
  'communityPassportAiCustom': 'Custom',
  'communityPassportAiCustomTitle': 'Describe your own direction',
  'communityPassportAiCustomHelp':
      'Use one short visual phrase. Links and instructions are removed.',
  'communityPassportDesignStep': 'Design emblem',
  'communityPassportIssueStep': 'Set up and issue',
  'communityPassportNextIssue': 'Next: set up issue',
  'communityPassportIssueConfirm': 'Review and issue badge',
  'communityPassportThemeFromArtwork': 'Colors from emblem',
  'communityPassportThemeCustom': 'Custom colors',
  'communityPassportThemeSurprise': 'Surprise me',
  'communityPassportThemePattern': 'Background detail',
  'communityPassportThemeAngle': 'Gradient direction',
  'communityPassportThemeIntensity': 'Intensity',
  'communityPassportThemeExtractFailed':
      'Could not extract colors from this emblem.',
  'communityPassportPatternNone': 'None',
  'communityPassportPatternGlow': 'Glow',
  'communityPassportPatternStars': 'Stars',
  'communityPassportPatternRings': 'Rings',
  'communityPassportPatternGrid': 'Grid',
  'communityPassportPatternGrain': 'Grain',
  'communityPassportStyleOcean': 'Ocean',
  'communityPassportStyleForest': 'Forest',
  'communityPassportStyleCandy': 'Candy',
  'communityPassportStyleMono': 'Monochrome',
  'communityPassportStyleRoyal': 'Royal',
  'communityPassportDraftConflict':
      'This draft was updated on another device. Reopen the studio to load the latest version.',
  'communityPassportDiscardDraft': 'Discard draft',
  'communityPassportDiscardDraftBody':
      'The unfinished design and its generated artwork will be deleted.',
};
