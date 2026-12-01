#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#include <errno.h>
#include "native_darwin.h"

// These entry points are never called by an ungranted ordinary profile. They
// never request permission. Completion is a producer receipt, not visual proof.
int xp3_notification_submit(const char *payload) {
 @autoreleasepool {
  NSData *raw=[NSData dataWithBytes:payload length:strlen(payload)];NSError *failure=nil;
  NSDictionary *n=[NSJSONSerialization JSONObjectWithData:raw options:0 error:&failure];if(!n || failure)return EINVAL;
  UNUserNotificationCenter *center=UNUserNotificationCenter.currentNotificationCenter;
  dispatch_semaphore_t settingsDone=dispatch_semaphore_create(0);__block UNNotificationSettings *settings;
  [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *value){settings=value;dispatch_semaphore_signal(settingsDone);}];
  if(dispatch_semaphore_wait(settingsDone,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC)))return EBUSY;
  if(settings.authorizationStatus!=UNAuthorizationStatusAuthorized && settings.authorizationStatus!=UNAuthorizationStatusProvisional)return EACCES;
  UNMutableNotificationContent *content=[UNMutableNotificationContent new];content.title=n[@"Title"];content.subtitle=n[@"Subtitle"];content.body=n[@"Body"];
  if([n[@"OpenURL"] length])content.userInfo=@{@"nativeOpenURL":n[@"OpenURL"]};
  NSString *identifier=n[@"Identifier"];dispatch_semaphore_t submitted=dispatch_semaphore_create(0);__block NSError *error;
  [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:identifier content:content trigger:nil] withCompletionHandler:^(NSError *value){error=value;dispatch_semaphore_signal(submitted);}];
  if(dispatch_semaphore_wait(submitted,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC))){[center removePendingNotificationRequestsWithIdentifiers:@[identifier]];return EBUSY;}
  return error?EIO:0;
 }
}
int xp3_notification_cancel(const char *identifier) {
 @autoreleasepool {
  UNUserNotificationCenter *center=UNUserNotificationCenter.currentNotificationCenter;NSString *key=@(identifier);
  [center removePendingNotificationRequestsWithIdentifiers:@[key]];[center removeDeliveredNotificationsWithIdentifiers:@[key]];
  dispatch_semaphore_t first=dispatch_semaphore_create(0),second=dispatch_semaphore_create(0);__block BOOL pending=YES,delivered=YES;
  [center getPendingNotificationRequestsWithCompletionHandler:^(NSArray<UNNotificationRequest *> *values){pending=NO;for(UNNotificationRequest *r in values)if([r.identifier isEqualToString:key])pending=YES;dispatch_semaphore_signal(first);}];
  [center getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *values){delivered=NO;for(UNNotification *r in values)if([r.request.identifier isEqualToString:key])delivered=YES;dispatch_semaphore_signal(second);}];
  if(dispatch_semaphore_wait(first,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC)) || dispatch_semaphore_wait(second,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC)))return EBUSY;
  return pending||delivered?EAGAIN:0;
 }
}
