#include "TestEnvironment.h"
#include <libgen.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/// Runs before any test: the home folder becomes .build/test-home in this checkout, for the tests and the `mbox` they
/// start. So tests never touch the user's indexes and preferences, and checkouts tested at the same time share nothing.
/// Vision also keeps its compiled models there: two programs compiling them into one cache at once make each other fail.
__attribute__((constructor)) static void useTestHome(void) {
    char file[PATH_MAX], home[PATH_MAX];
    strlcpy(file, __FILE__, sizeof file);
    snprintf(home, sizeof home, "%s/../../.build/test-home", dirname(file));
    setenv("CFFIXED_USER_HOME", home, 1);
}
