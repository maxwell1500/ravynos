/*
 * CoreLocation -- Objective-C classes for ravynOS.
 */
#import <Foundation/Foundation.h>
#import <math.h>

NSString *const kCLErrorDomain __attribute__((visibility("default"))) = @"kCLErrorDomain";

typedef double CLLocationDegrees;
typedef double CLLocationAccuracy;
typedef double CLLocationDistance;
typedef double CLLocationSpeed;
typedef double CLLocationDirection;

typedef struct {
	CLLocationDegrees latitude;
	CLLocationDegrees longitude;
} CLLocationCoordinate2D;

typedef NSInteger CLAuthorizationStatus;
enum {
	kCLAuthorizationStatusNotDetermined = 0,
	kCLAuthorizationStatusRestricted = 1,
	kCLAuthorizationStatusDenied = 2,
	kCLAuthorizationStatusAuthorizedAlways = 3,
	kCLAuthorizationStatusAuthorizedWhenInUse = 4
};

enum {
	kCLErrorLocationUnknown = 0,
	kCLErrorDenied = 1
};

extern const double kCLLocationAccuracyBest;
extern const double kCLDistanceFilterNone;

@protocol CLLocationManagerDelegate <NSObject>
@optional
- (void)locationManager:(id)manager didUpdateLocations:(NSArray *)locations;
- (void)locationManager:(id)manager didFailWithError:(NSError *)error;
- (void)locationManager:(id)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status;
- (void)locationManagerDidChangeAuthorization:(id)manager;
@end

__attribute__((visibility("default")))
@interface CLLocation : NSObject <NSCopying>
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@property (nonatomic, readonly) CLLocationDistance altitude;
@property (nonatomic, readonly) CLLocationAccuracy horizontalAccuracy;
@property (nonatomic, readonly) CLLocationAccuracy verticalAccuracy;
@property (nonatomic, readonly) CLLocationDirection course;
@property (nonatomic, readonly) CLLocationSpeed speed;
@property (nonatomic, readonly, copy) NSDate *timestamp;

- (instancetype)initWithLatitude:(CLLocationDegrees)latitude
                       longitude:(CLLocationDegrees)longitude;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                         timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                            course:(CLLocationDirection)course
                             speed:(CLLocationSpeed)speed
                         timestamp:(NSDate *)timestamp;
- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location;
@end

@implementation CLLocation

- (instancetype)init
{
	CLLocationCoordinate2D zero = { 0.0, 0.0 };
	return [self initWithCoordinate:zero
	                       altitude:0.0
	             horizontalAccuracy:-1.0
	               verticalAccuracy:-1.0
	                         course:-1.0
	                          speed:-1.0
	                      timestamp:[NSDate date]];
}

- (instancetype)initWithLatitude:(CLLocationDegrees)latitude
                       longitude:(CLLocationDegrees)longitude
{
	CLLocationCoordinate2D coord = { latitude, longitude };
	return [self initWithCoordinate:coord
	                       altitude:0.0
	             horizontalAccuracy:0.0
	               verticalAccuracy:-1.0
	                         course:-1.0
	                          speed:-1.0
	                      timestamp:[NSDate date]];
}

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                         timestamp:(NSDate *)timestamp
{
	return [self initWithCoordinate:coordinate
	                       altitude:altitude
	             horizontalAccuracy:hAccuracy
	               verticalAccuracy:vAccuracy
	                         course:-1.0
	                          speed:-1.0
	                      timestamp:timestamp];
}

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)hAccuracy
                  verticalAccuracy:(CLLocationAccuracy)vAccuracy
                            course:(CLLocationDirection)course
                             speed:(CLLocationSpeed)speed
                         timestamp:(NSDate *)timestamp
{
	self = [super init];
	if (self) {
		_coordinate = coordinate;
		_altitude = altitude;
		_horizontalAccuracy = hAccuracy;
		_verticalAccuracy = vAccuracy;
		_course = course;
		_speed = speed;
		_timestamp = timestamp ? [timestamp copy] : [NSDate date];
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	return [[[self class] allocWithZone:zone] initWithCoordinate:_coordinate
	                                                    altitude:_altitude
	                                          horizontalAccuracy:_horizontalAccuracy
	                                            verticalAccuracy:_verticalAccuracy
	                                                      course:_course
	                                                       speed:_speed
	                                                   timestamp:_timestamp];
}

- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location
{
	if (!location)
		return 0.0;

	const double kEarthRadiusMeters = 6371000.0;
	const double degToRad = M_PI / 180.0;
	double lat1 = _coordinate.latitude * degToRad;
	double lon1 = _coordinate.longitude * degToRad;
	double lat2 = location.coordinate.latitude * degToRad;
	double lon2 = location.coordinate.longitude * degToRad;
	double dlat = lat2 - lat1;
	double dlon = lon2 - lon1;
	double a = sin(dlat * 0.5) * sin(dlat * 0.5) +
	    cos(lat1) * cos(lat2) * sin(dlon * 0.5) * sin(dlon * 0.5);
	double c = 2.0 * atan2(sqrt(a), sqrt(1.0 - a));
	return kEarthRadiusMeters * c;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<CLLocation: (%+.8f, %+.8f) +/- %.2fm>",
	    _coordinate.latitude, _coordinate.longitude, _horizontalAccuracy];
}

@end

__attribute__((visibility("default")))
@interface CLLocationManager : NSObject {
	BOOL _updatingLocation;
}
@property (nonatomic, weak) id<CLLocationManagerDelegate> delegate;
@property (nonatomic, assign) CLLocationAccuracy desiredAccuracy;
@property (nonatomic, assign) CLLocationDistance distanceFilter;
@property (nonatomic, copy) NSString *purpose;
@property (nonatomic, assign) BOOL pausesLocationUpdatesAutomatically;
@property (nonatomic, assign) BOOL allowsBackgroundLocationUpdates;
@property (nonatomic, assign) BOOL showsBackgroundLocationIndicator;
@property (nonatomic, assign) NSInteger activityType;
@property (nonatomic, readonly, strong) CLLocation *location;
@property (nonatomic, readonly) CLAuthorizationStatus authorizationStatus;

+ (BOOL)locationServicesEnabled;
+ (CLAuthorizationStatus)authorizationStatus;
+ (BOOL)headingAvailable;
+ (BOOL)significantLocationChangeMonitoringAvailable;
+ (BOOL)isMonitoringAvailableForClass:(Class)regionClass;
+ (BOOL)isRangingAvailable;

- (void)requestWhenInUseAuthorization;
- (void)requestAlwaysAuthorization;
- (void)startUpdatingLocation;
- (void)stopUpdatingLocation;
- (void)requestLocation;
- (void)startUpdatingHeading;
- (void)stopUpdatingHeading;
- (void)startMonitoringSignificantLocationChanges;
- (void)stopMonitoringSignificantLocationChanges;
@end

@implementation CLLocationManager

- (instancetype)init
{
	self = [super init];
	if (self) {
		_desiredAccuracy = kCLLocationAccuracyBest;
		_distanceFilter = kCLDistanceFilterNone;
		_pausesLocationUpdatesAutomatically = YES;
	}
	return self;
}

+ (BOOL)locationServicesEnabled
{
	return NO;
}

+ (CLAuthorizationStatus)authorizationStatus
{
	return kCLAuthorizationStatusDenied;
}

+ (BOOL)headingAvailable
{
	return NO;
}

+ (BOOL)significantLocationChangeMonitoringAvailable
{
	return NO;
}

+ (BOOL)isMonitoringAvailableForClass:(Class)regionClass
{
	(void)regionClass;
	return NO;
}

+ (BOOL)isRangingAvailable
{
	return NO;
}

- (CLAuthorizationStatus)authorizationStatus
{
	return kCLAuthorizationStatusDenied;
}

- (CLLocation *)location
{
	return nil;
}

- (void)_notifyDeniedAuthorization
{
	id<CLLocationManagerDelegate> del = _delegate;
	if ([del respondsToSelector:@selector(locationManager:didChangeAuthorizationStatus:)])
		[del locationManager:self didChangeAuthorizationStatus:kCLAuthorizationStatusDenied];
	if ([del respondsToSelector:@selector(locationManagerDidChangeAuthorization:)])
		[del locationManagerDidChangeAuthorization:self];
}

- (void)_notifyLocationDeniedError
{
	id<CLLocationManagerDelegate> del = _delegate;
	if ([del respondsToSelector:@selector(locationManager:didFailWithError:)]) {
		NSDictionary *info = @{
			NSLocalizedDescriptionKey: @"Location services are disabled."
		};
		NSError *error = [NSError errorWithDomain:kCLErrorDomain
		                                     code:kCLErrorDenied
		                                 userInfo:info];
		[del locationManager:self didFailWithError:error];
	}
}

- (void)requestWhenInUseAuthorization
{
	[self _notifyDeniedAuthorization];
}

- (void)requestAlwaysAuthorization
{
	[self _notifyDeniedAuthorization];
}

- (void)startUpdatingLocation
{
	_updatingLocation = YES;
	[self _notifyLocationDeniedError];
}

- (void)stopUpdatingLocation
{
	_updatingLocation = NO;
}

- (void)requestLocation
{
	[self _notifyLocationDeniedError];
}

- (void)startUpdatingHeading
{
}

- (void)stopUpdatingHeading
{
}

- (void)startMonitoringSignificantLocationChanges
{
	[self _notifyLocationDeniedError];
}

- (void)stopMonitoringSignificantLocationChanges
{
}

@end
