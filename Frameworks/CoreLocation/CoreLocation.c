/*
 * CoreLocation -- ravynOS CoreLocation constants.
 */
#include <math.h>

#define CL_EXPORT __attribute__((visibility("default")))

/*
 * CLLocation accuracy and distance filter constants.
 */
const double kCLLocationAccuracyBest CL_EXPORT = -1.0;
const double kCLLocationAccuracyBestForNavigation CL_EXPORT = -2.0;
const double kCLLocationAccuracyNearestTenMeters CL_EXPORT = 10.0;
const double kCLLocationAccuracyHundredMeters CL_EXPORT = 100.0;
const double kCLLocationAccuracyKilometer CL_EXPORT = 1000.0;
const double kCLLocationAccuracyThreeKilometers CL_EXPORT = 3000.0;
const double kCLDistanceFilterNone CL_EXPORT = -1.0;
