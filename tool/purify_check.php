<?php

/**
 * Notes-sanitizer oracle — runs the REAL server `Purify::clean` offline.
 *
 * Reads a JSON array of strings (argv[1] file path, else stdin) and prints a
 * JSON array of each one as the server stores it: `Purify::clean($s, true)`,
 * which `Request.php` runs over `public_notes` / `private_notes` / `terms` /
 * `footer` on every save. Used by `test/utils/notes_tables_server_test.dart`
 * to prove that what the notes editor writes for a table is left alone by the
 * server, and to regenerate the stored shapes in `test/_html_table_fixtures.dart`.
 *
 * Loads `app/Services/Pdf/Purify.php` from the canonical server checkout
 * (CLAUDE.md § Reference points), override with INVOICENINJA_SRC. The two
 * framework helpers it calls are stubbed; `ImageFetcher` is never reached,
 * since image inlining is off for a save.
 *
 * Skips gracefully (exit 0, `{"skipped":…}`) when the checkout is absent, so
 * the Dart test reports SKIPPED rather than failing on a machine without it.
 */

namespace {
    if (!function_exists('config')) {
        function config($key) { return false; }
    }
    if (!function_exists('nlog')) {
        function nlog($message) { fwrite(STDERR, "nlog: $message\n"); }
    }

    $src = getenv('INVOICENINJA_SRC') ?: '/Users/hillel/Code/invoiceninja';
    $purify = "$src/app/Services/Pdf/Purify.php";
    if (!is_file($purify)) {
        echo json_encode(['skipped' => "no server checkout at $src"]);
        exit(0);
    }
    require $purify;

    $input = isset($argv[1]) ? file_get_contents($argv[1]) : stream_get_contents(STDIN);
    $values = json_decode($input, true);
    $out = array_map(fn ($value) => \App\Services\Pdf\Purify::clean($value, true), $values);
    echo json_encode($out, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
}
