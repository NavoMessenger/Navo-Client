import 'package:flutter/material.dart';
import 'package:heroicons_flutter/heroicons_flutter.dart';

class AppIconData {
  const AppIconData(this.data);

  final IconData data;
}

class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final AppIconData icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return Icon(
      icon.data,
      size: size,
      color: color,
      semanticLabel: semanticLabel,
    );
  }
}

class HeroAppIcons {
  const HeroAppIcons._();

  static AppIconData next(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl
      ? chevronLeft
      : chevronRight;
  static AppIconData back(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl
      ? chevronRight
      : chevronLeft;

  static const angleDown = AppIconData(HeroiconsOutline.chevronDown);
  static const arrowDown = AppIconData(HeroiconsOutline.arrowDown);
  static const arrowUp = AppIconData(HeroiconsOutline.arrowUp);
  static const arrowsRotate = AppIconData(NavoGlyph.arrowsRotate);
  static const arrowsUpDown = AppIconData(HeroiconsOutline.arrowsUpDown);
  static const at = AppIconData(HeroiconsOutline.atSymbol);
  static const ban = AppIconData(HeroiconsOutline.noSymbol);
  static const bars = AppIconData(HeroiconsOutline.bars3);
  static const bell = AppIconData(HeroiconsOutline.bell);
  static const bellSlash = AppIconData(HeroiconsOutline.bellSlash);
  static const camera = AppIconData(HeroiconsOutline.camera);
  static const check = AppIconData(NavoGlyph.check);
  static const checkDouble = AppIconData(HeroiconsOutline.check);
  static const chevronDown = AppIconData(NavoGlyph.chevronDown);
  static const chevronLeft = AppIconData(HeroiconsOutline.chevronLeft);
  static const chevronRight = AppIconData(HeroiconsOutline.chevronRight);
  static const chevronUp = AppIconData(NavoGlyph.chevronUp);
  static const circle = AppIconData(HeroiconsOutline.stopCircle);
  static const circleCheck = AppIconData(NavoGlyph.circleCheck);
  static const circleHalfStroke = AppIconData(HeroiconsOutline.moon);
  static const circleInfo = AppIconData(HeroiconsOutline.informationCircle);
  static const circleMinus = AppIconData(NavoGlyph.circleMinus);
  static const circleNotch = AppIconData(HeroiconsOutline.arrowPath);
  static const circlePlus = AppIconData(HeroiconsOutline.plusCircle);
  static const circleUser = AppIconData(NavoGlyph.circleUser);
  static const circleXmark = AppIconData(HeroiconsOutline.xCircle);
  static const collapse = AppIconData(HeroiconsOutline.arrowsPointingIn);
  static const clock = AppIconData(NavoGlyph.clock);
  static const code = AppIconData(HeroiconsOutline.codeBracket);
  static const cloudArrowDown = AppIconData(HeroiconsOutline.cloudArrowDown);
  static const comment = AppIconData(HeroiconsOutline.chatBubbleOvalLeft);
  static const comments = AppIconData(HeroiconsOutline.chatBubbleLeftRight);
  static const compactDisc = AppIconData(HeroiconsOutline.circleStack);
  static const computerDesktop = AppIconData(HeroiconsOutline.computerDesktop);
  static const copy = AppIconData(NavoGlyph.copy);
  static const crop = AppIconData(HeroiconsOutline.viewfinderCircle);
  static const download = AppIconData(NavoGlyph.download);
  static const droplet = AppIconData(HeroiconsOutline.beaker);
  static const ellipsis = AppIconData(NavoGlyph.ellipsis);
  static const ellipsisVertical = AppIconData(
    HeroiconsOutline.ellipsisVertical,
  );
  static const expand = AppIconData(HeroiconsOutline.arrowsPointingOut);
  static const eye = AppIconData(NavoGlyph.eye);
  static const eyeSlash = AppIconData(NavoGlyph.eyeSlash);
  static const file = AppIconData(HeroiconsOutline.document);
  static const filter = AppIconData(HeroiconsOutline.funnel);
  static const gift = AppIconData(HeroiconsOutline.gift);
  static const flash = AppIconData(HeroiconsOutline.bolt);
  static const folder = AppIconData(HeroiconsOutline.folder);
  static const font = AppIconData(HeroiconsOutline.documentText);
  static const gear = AppIconData(HeroiconsOutline.cog6Tooth);
  static const globe = AppIconData(HeroiconsOutline.globeAlt);
  static const grip = AppIconData(HeroiconsOutline.squares2x2);
  static const hashtag = AppIconData(HeroiconsOutline.hashtag);
  static const heart = AppIconData(HeroiconsOutline.heart);
  static const idBadge = AppIconData(HeroiconsOutline.identification);
  static const image = AppIconData(NavoGlyph.image);
  static const images = AppIconData(HeroiconsOutline.photo);
  static const archiveBox = AppIconData(HeroiconsOutline.archiveBox);
  static const inbox = AppIconData(HeroiconsOutline.inbox);
  static const language = AppIconData(HeroiconsOutline.language);
  static const key = AppIconData(HeroiconsOutline.key);
  static const link = AppIconData(NavoGlyph.link);
  static const listCheck = AppIconData(HeroiconsOutline.listBullet);
  static const locationDot = AppIconData(HeroiconsOutline.mapPin);
  static const locationPin = AppIconData(HeroiconsOutline.mapPin);
  static const lock = AppIconData(NavoGlyph.lock);
  static const magnifyingGlass = AppIconData(NavoGlyph.magnifyingGlass);
  static const message = AppIconData(HeroiconsOutline.chatBubbleLeft);
  static const microphone = AppIconData(HeroiconsOutline.microphone);
  static const microphoneSlash = AppIconData(HeroiconsOutline.noSymbol);
  static const minus = AppIconData(HeroiconsOutline.minus);
  static const mobileScreenButton = AppIconData(
    HeroiconsOutline.devicePhoneMobile,
  );
  static const moon = AppIconData(HeroiconsOutline.moon);
  static const music = AppIconData(HeroiconsOutline.musicalNote);
  static const networkWired = AppIconData(HeroiconsOutline.serverStack);
  static const objectGroup = AppIconData(HeroiconsOutline.square3Stack3d);
  static const palette = AppIconData(HeroiconsOutline.swatch);
  static const paperPlane = AppIconData(NavoGlyph.paperPlane);
  static const pause = AppIconData(HeroiconsOutline.pause);
  static const pen = AppIconData(NavoGlyph.pen);
  static const penToSquare = AppIconData(HeroiconsOutline.pencilSquare);
  static const phone = AppIconData(HeroiconsOutline.phone);
  static const phoneSlash = AppIconData(HeroiconsOutline.phoneXMark);
  static const pictureInPicture = AppIconData(HeroiconsOutline.rectangleStack);
  static const play = AppIconData(HeroiconsOutline.play);
  static const plus = AppIconData(NavoGlyph.plus);
  static const qrcode = AppIconData(HeroiconsOutline.qrCode);
  static const quoteLeft = AppIconData(
    HeroiconsOutline.chatBubbleBottomCenterText,
  );
  static const reply = AppIconData(HeroiconsOutline.arrowUturnLeft);
  static const rightFromBracket = AppIconData(
    HeroiconsOutline.arrowRightStartOnRectangle,
  );
  static const rotate = AppIconData(HeroiconsOutline.arrowPathRoundedSquare);
  static const rotateLeft = AppIconData(HeroiconsOutline.arrowUturnLeft);
  static const rotateRight = AppIconData(HeroiconsOutline.arrowUturnRight);
  static const share = AppIconData(NavoGlyph.share);
  static const shieldHalved = AppIconData(HeroiconsOutline.shieldCheck);
  static const sliders = AppIconData(NavoGlyph.sliders);
  static const solidBell = AppIconData(HeroiconsSolid.bell);
  static const solidCircle = AppIconData(HeroiconsSolid.stopCircle);
  static const solidCircleUser = AppIconData(HeroiconsSolid.userCircle);
  static const solidCircleXmark = AppIconData(HeroiconsSolid.xCircle);
  static const solidFaceSmile = AppIconData(HeroiconsSolid.faceSmile);
  static const keyboard = AppIconData(Icons.keyboard_alt_outlined);
  static const solidFile = AppIconData(HeroiconsSolid.document);
  static const solidFileVideo = AppIconData(HeroiconsSolid.videoCamera);
  static const solidFolder = AppIconData(HeroiconsSolid.folder);
  static const solidImage = AppIconData(HeroiconsSolid.photo);
  static const solidMessage = AppIconData(HeroiconsSolid.chatBubbleLeft);
  static const solidMoon = AppIconData(HeroiconsSolid.moon);
  static const solidPaperPlane = AppIconData(HeroiconsSolid.paperAirplane);
  static const solidStar = AppIconData(HeroiconsSolid.star);
  static const solidSun = AppIconData(HeroiconsSolid.sun);
  static const square = AppIconData(HeroiconsOutline.stop);
  static const star = AppIconData(HeroiconsOutline.star);
  static const stopwatch = AppIconData(HeroiconsOutline.clock);
  static const sun = AppIconData(HeroiconsOutline.sun);
  static const tableCells = AppIconData(HeroiconsOutline.tableCells);
  static const tableColumns = AppIconData(HeroiconsOutline.rectangleGroup);
  static const thumbsUp = AppIconData(HeroiconsOutline.handThumbUp);
  static const thumbtack = AppIconData(HeroiconsOutline.bookmark);
  static const towerBroadcast = AppIconData(HeroiconsOutline.rss);
  static const trash = AppIconData(NavoGlyph.trash);
  static const triangleExclamation = AppIconData(
    HeroiconsOutline.exclamationTriangle,
  );
  static const upload = AppIconData(HeroiconsOutline.arrowUpTray);
  static const userPlus = AppIconData(HeroiconsOutline.userPlus);
  static const users = AppIconData(NavoGlyph.users);
  static const video = AppIconData(HeroiconsOutline.videoCamera);
  static const volumeHigh = AppIconData(HeroiconsOutline.speakerWave);
  static const volumeXmark = AppIconData(HeroiconsOutline.speakerXMark);
  static const wandMagicSparkles = AppIconData(NavoGlyph.wandMagicSparkles);
  static const window = AppIconData(HeroiconsOutline.window);
  static const xmark = AppIconData(NavoGlyph.xmark);
}

/// Const IconData counterparts for framework slots requiring an IconData.
abstract final class NavoGlyph {
  // Heroicons chevrons have a fixed direction. Resolve navigation from the
  // local reading order, including RTL panels in auxiliary windows.
  static IconData next(BuildContext context) => HeroAppIcons.next(context).data;
  static IconData back(BuildContext context) => HeroAppIcons.back(context).data;

  static const circleMinus = HeroiconsOutline.minusCircle;
  static const ellipsisVertical = HeroiconsOutline.ellipsisVertical;
  static const eye = HeroiconsOutline.eye;
  static const eyeSlash = HeroiconsOutline.eyeSlash;
  static const grid = HeroiconsOutline.squares2x2;
  static const person = HeroiconsOutline.user;
  static const personAdd = HeroiconsOutline.userPlus;
  static const warning = HeroiconsOutline.exclamationTriangle;
  static const arrowsRotate = HeroiconsOutline.arrowPath;
  static const check = HeroiconsOutline.check;
  static const chevronDown = HeroiconsOutline.chevronDown;
  static const chevronUp = HeroiconsOutline.chevronUp;
  static const circleCheck = HeroiconsOutline.checkCircle;
  static const circleUser = HeroiconsOutline.userCircle;
  static const clock = HeroiconsOutline.clock;
  static const copy = HeroiconsOutline.documentDuplicate;
  static const download = HeroiconsOutline.arrowDownTray;
  static const ellipsis = HeroiconsOutline.ellipsisHorizontal;
  static const image = HeroiconsOutline.photo;
  static const link = HeroiconsOutline.link;
  static const lock = HeroiconsOutline.lockClosed;
  static const magnifyingGlass = HeroiconsOutline.magnifyingGlass;
  static const paperPlane = HeroiconsOutline.paperAirplane;
  static const pen = HeroiconsOutline.pencil;
  static const plus = HeroiconsOutline.plus;
  static const share = HeroiconsOutline.share;
  static const sliders = HeroiconsOutline.adjustmentsHorizontal;
  static const trash = HeroiconsOutline.trash;
  static const users = HeroiconsOutline.userGroup;
  static const usersSolid = HeroiconsSolid.userGroup;
  static const wandMagicSparkles = HeroiconsOutline.sparkles;
  static const xmark = HeroiconsOutline.xMark;
}
