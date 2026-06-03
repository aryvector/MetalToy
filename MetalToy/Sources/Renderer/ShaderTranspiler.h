#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ShaderTranspiler : NSObject

+ (nullable NSString *)compileShadertoyToMSL:(NSString *)shadertoyGLSL
                                       error:(NSString * _Nullable * _Nullable)errorOut;

+ (NSArray<NSNumber *> *)detectTextureChannels:(NSString *)shadertoyGLSL;

@end

NS_ASSUME_NONNULL_END
