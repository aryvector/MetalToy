.PHONY: all libs submodules clean distclean help

JOBS := $(shell sysctl -n hw.ncpu 2>/dev/null || echo 4)
ROOT := $(CURDIR)
BUILD := $(ROOT)/build
VENDOR := $(ROOT)/vendor
INSTALL := $(BUILD)/install

all: libs

help:
	@echo "MetalToy build helpers"
	@echo ""
	@echo "  make submodules  - init vendor/glslang and vendor/SPIRV-Cross (git submodules)"
	@echo "  make libs        - build and install transpiler static libraries to build/install"
	@echo "  make clean       - remove build/"
	@echo "  make distclean   - clean + reset vendored trees"

submodules:
	@if [ ! -f $(VENDOR)/glslang/CMakeLists.txt ]; then \
		git submodule update --init --recursive; \
	fi

# SPIRV-Tools is fetched by glslang's update script (not a git submodule).
$(BUILD)/glslang/.deps: submodules
	@mkdir -p $(BUILD)/glslang
	@if [ ! -f $(VENDOR)/glslang/External/spirv-tools/CMakeLists.txt ]; then \
		cd $(VENDOR)/glslang && python3 update_glslang_sources.py; \
	fi
	@touch $@

$(BUILD)/glslang/.built: $(BUILD)/glslang/.deps
	@mkdir -p $(BUILD)/glslang
	cmake -S $(VENDOR)/glslang -B $(BUILD)/glslang \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
		-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
		-DENABLE_SPVREMAPPER=OFF \
		-DENABLE_GLSLANG_BINARIES=OFF \
		-DENABLE_CTEST=OFF \
		-DBUILD_SHARED_LIBS=OFF \
		-DCMAKE_INSTALL_PREFIX=$(INSTALL)
	cmake --build $(BUILD)/glslang --config Release -j$(JOBS)
	cmake --install $(BUILD)/glslang
	@touch $@

$(BUILD)/spirv-cross/.built: submodules
	@mkdir -p $(BUILD)/spirv-cross
	cmake -S $(VENDOR)/SPIRV-Cross -B $(BUILD)/spirv-cross \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
		-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
		-DSPIRV_CROSS_STATIC=ON \
		-DSPIRV_CROSS_CLI=OFF \
		-DSPIRV_CROSS_ENABLE_TESTS=OFF \
		-DCMAKE_INSTALL_PREFIX=$(INSTALL)
	cmake --build $(BUILD)/spirv-cross --config Release -j$(JOBS)
	cmake --install $(BUILD)/spirv-cross
	@touch $@

libs: $(BUILD)/glslang/.built $(BUILD)/spirv-cross/.built
	@echo "Transpiler libraries installed to $(INSTALL)"

clean:
	rm -rf $(BUILD)

distclean: clean
	@if [ -d $(VENDOR)/glslang/.git ]; then \
		cd $(VENDOR)/glslang && git clean -fdx && git submodule foreach --recursive git clean -fdx; \
	fi
	@if [ -d $(VENDOR)/SPIRV-Cross/.git ]; then \
		cd $(VENDOR)/SPIRV-Cross && git clean -fdx; \
	fi
