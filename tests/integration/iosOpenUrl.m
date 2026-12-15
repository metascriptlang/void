#import <UIKit/UIKit.h>
#include "../../src/host/iosApp.h"
#include "iosOpenUrl.h"

static void opened(void *url) {
	NSLog(@"opened %@", ((__bridge NSURL *)url).absoluteString);
}

static BOOL continueActivity(NSString *type, NSString *page) {
	NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:type];
	if (page) activity.webpageURL = [NSURL URLWithString:page];
	UIApplication *app = UIApplication.sharedApplication;
	return [app.delegate application:app continueUserActivity:activity restorationHandler:^(NSArray *restored) { (void)restored; }];
}

void openUrlWatch(void) {
	voidIosSetUrlHandler(opened);
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
		const BOOL web = continueActivity(NSUserActivityTypeBrowsingWeb, @"https://void.dev/duel/7");
		const BOOL other = continueActivity(@"dev.void.other", nil);
		NSLog(@"took web %d other %d", web, other);
		[UIApplication.sharedApplication openURL:[NSURL URLWithString:@"voidopenurl://duel/42?from=running"] options:@{} completionHandler:nil];
	});
}
