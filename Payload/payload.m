// The code the app downloads, checks, signs on the phone and loads (SideStepPayloadKit).
// Built as an unsigned arm64 dylib by the GitHub workflow; PAYLOAD_VERSION is the release tag.
#import <UIKit/UIKit.h>
#include <stdio.h>

#ifndef PAYLOAD_VERSION
#define PAYLOAD_VERSION "dev"
#endif

#define EXPORT __attribute__((visibility("default")))

/// The shell API this payload was built for.
EXPORT int sidestep_payload_api(void) { return 1; }

EXPORT const char *sidestep_payload_version(void) {
    static char buf[256];
    snprintf(buf, sizeof buf, "payload %s, native code running on iOS %s",
             PAYLOAD_VERSION, UIDevice.currentDevice.systemVersion.UTF8String);
    return buf;
}

/// The payload's UI. Returned retained: the shell takes ownership.
EXPORT void *sidestep_payload_root(void) {
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemTealColor;

    UILabel *label = [UILabel new];
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.text = [NSString stringWithFormat:
        @"This screen was drawn by native code downloaded from GitHub, checked against its author's signature, and signed on this phone.\n\nPayload %s",
        PAYLOAD_VERSION];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [label.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor constant:32],
        [label.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor constant:-32],
    ]];
    return (__bridge_retained void *)vc;
}
