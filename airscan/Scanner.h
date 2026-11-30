// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>

extern NSString *const ScannerName;
extern NSString *const JobPath;

@interface OpenScanner : NSObject
- (instancetype)initWithHost:(NSString *)host helper:(NSString *)helper;
@property(readonly) NSString *uuid;
- (NSData *)capabilities;
- (NSData *)status;
- (void)stop;
- (NSInteger)createJob:(NSData *)ticket location:(NSString **)location;
- (NSInteger)cancelJob:(NSString *)path;
- (NSInteger)document:(NSString *)path file:(NSFileHandle **)file format:(NSString **)format;
@end
