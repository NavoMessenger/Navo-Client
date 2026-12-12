// Thin root entrypoint so `dart run setup.dart <target>` works from the repo
// root without `cd buildscripts` (see buildscripts/setup.dart).
import 'buildscripts/setup.dart' as setup;

Future<void> main(List<String> args) => setup.main(args);
