#include <std_include.hpp>
#include "loader/component_loader.hpp"

#include "console.hpp"
#include "command.hpp"
#include "scheduler.hpp"
#include "screenshot.hpp"

#include "game/game.hpp"

#include <utils/cryptography.hpp>
#include <utils/hook.hpp>
#include <utils/io.hpp>
#include <utils/string.hpp>

#include <dxgi1_2.h>

#include <condition_variable>
#include <atomic>

#define STB_IMAGE_WRITE_IMPLEMENTATION
#include <stb_image_write.h>

// MWX: native screenshot of the rendered frame.
//
// The frame is copied out of the D3D11 back buffer when the game calls Present, so it works
// without focus and while another window covers the game. The swapchain is not in the game's
// symbol list, so a small hidden window + swapchain is created once to get the interface
// vtable; the Present entry of that vtable is hooked (the game's swapchain uses the same one).

namespace screenshot
{
	namespace
	{
		struct request_t
		{
			bool pending = false;
			double scale = 1.0;
			bool has_region = false;
			int x = 0;
			int y = 0;
			int width = 0;
			int height = 0;
			std::string path;
		};

		std::mutex mutex;
		std::condition_variable cv;
		request_t request;
		nlohmann::json result;
		bool result_ready = false;

		utils::hook::detour present_hook;
		utils::hook::detour present1_hook;

		// diagnostics: how often the hooked Present(s) actually ran
		std::atomic<unsigned> present_calls{0};

		// one capture at a time, driven from the renderer pipeline: queue the GPU copy, then poll
		// the readback without waiting (a blocking Map on the render thread is what wedged the
		// client - see docs/backlog.md, SHOT-2)
		struct pipeline_capture_t
		{
			ID3D11Texture2D* staging = nullptr;
			ID3D11Query* query = nullptr;
			D3D11_TEXTURE2D_DESC desc{};
		};

		pipeline_capture_t pipeline_capture;
		bool capture_active = false;
		unsigned capture_frames = 0;

		std::int64_t now_ms()
		{
			return std::chrono::duration_cast<std::chrono::milliseconds>(
				std::chrono::steady_clock::now().time_since_epoch()).count();
		}

		bool format_supported(const DXGI_FORMAT format)
		{
			return format == DXGI_FORMAT_R8G8B8A8_UNORM || format == DXGI_FORMAT_R8G8B8A8_UNORM_SRGB ||
				format == DXGI_FORMAT_B8G8R8A8_UNORM || format == DXGI_FORMAT_B8G8R8A8_UNORM_SRGB ||
				format == DXGI_FORMAT_B8G8R8X8_UNORM;
		}

		using present_t = HRESULT(WINAPI*)(IDXGISwapChain*, UINT, UINT);
		using present1_t = HRESULT(WINAPI*)(IDXGISwapChain1*, UINT, UINT, const DXGI_PRESENT_PARAMETERS*);

		std::string timestamp()
		{
			const auto now = std::chrono::system_clock::now();
			const auto time = std::chrono::system_clock::to_time_t(now);
			const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count() % 1000;

			std::tm local{};
			localtime_s(&local, &time);

			return utils::string::va("%04d-%02d-%02d_%02d-%02d-%02d-%03d", local.tm_year + 1900, local.tm_mon + 1,
				local.tm_mday, local.tm_hour, local.tm_min, local.tm_sec, static_cast<int>(ms));
		}

		// scaled/cropped copy of the back buffer, as RGBA. `bgra` says which channel order the
		// source really has: the formats the capture accepts are R8G8B8A8 and B8G8R8A8, and
		// swapping a real RGBA back buffer turns red into blue (the extinguisher/stocks bug).
		std::vector<std::uint8_t> transform(const std::uint8_t* pixels, const int stride, int width, int height,
			const request_t& req, const bool bgra, int* out_width, int* out_height)
		{
			int left = 0;
			int top = 0;
			int right = width;
			int bottom = height;

			if (req.has_region)
			{
				left = std::clamp(req.x, 0, width - 1);
				top = std::clamp(req.y, 0, height - 1);
				right = std::clamp(req.x + req.width, left + 1, width);
				bottom = std::clamp(req.y + req.height, top + 1, height);
			}

			const auto crop_width = right - left;
			const auto crop_height = bottom - top;

			const auto scale = req.scale > 0.0 ? req.scale : 1.0;
			const auto out_w = std::max(1, static_cast<int>(crop_width * scale));
			const auto out_h = std::max(1, static_cast<int>(crop_height * scale));

			std::vector<std::uint8_t> rgba(static_cast<size_t>(out_w) * out_h * 4);

			for (auto y = 0; y < out_h; ++y)
			{
				const auto src_y = top + static_cast<int>(y / scale);
				const auto* src_row = pixels + static_cast<size_t>(src_y) * stride;

				for (auto x = 0; x < out_w; ++x)
				{
					const auto src_x = left + static_cast<int>(x / scale);
					const auto* src = src_row + static_cast<size_t>(src_x) * 4;
					auto* dst = &rgba[(static_cast<size_t>(y) * out_w + x) * 4];

					dst[0] = bgra ? src[2] : src[0];
					dst[1] = src[1];
					dst[2] = bgra ? src[0] : src[2];
					dst[3] = 255;
				}
			}

			*out_width = out_w;
			*out_height = out_h;
			return rgba;
		}

		void publish(nlohmann::json value)
		{
			std::lock_guard _(mutex);
			result = std::move(value);
			result_ready = true;
			cv.notify_all();
		}

		// scaled/cropped PNG of a mapped frame, written and published (shared by the Present hook
		// and the renderer-pipeline capture)
		bool publish_pixels(const std::uint8_t* pixels, const int row_pitch, const D3D11_TEXTURE2D_DESC& desc)
		{
			request_t req{};
			{
				std::lock_guard _(mutex);
				req = request;
			}

			int width = 0;
			int height = 0;
			const auto bgra = desc.Format == DXGI_FORMAT_B8G8R8A8_UNORM ||
				desc.Format == DXGI_FORMAT_B8G8R8A8_UNORM_SRGB ||
				desc.Format == DXGI_FORMAT_B8G8R8X8_UNORM;
			const auto rgba = transform(pixels, row_pitch, static_cast<int>(desc.Width),
				static_cast<int>(desc.Height), req, bgra, &width, &height);

			int png_size = 0;
			auto* png = stbi_write_png_to_mem(rgba.data(), width * 4, width, height, 4, &png_size);
			if (!png)
			{
				return false;
			}

			const auto free_png = gsl::finally([&] { STBIW_FREE(png); });

			auto path = req.path;
			if (path.empty())
			{
				utils::io::create_directory("mwx-screenshots");
				path = "mwx-screenshots/" + timestamp() + ".png";
			}

			const std::string data(reinterpret_cast<const char*>(png), static_cast<size_t>(png_size));
			utils::io::write_file(path, data);

			nlohmann::json value{};
			value["path"] = path;
			value["width"] = width;
			value["height"] = height;
			value["png_base64"] = utils::cryptography::base64::encode(data);

			console::info("[screenshot] %s (%ix%i)\n", path.data(), width, height);

			publish(std::move(value));
			return true;
		}

		// queues the GPU copy of `texture` into a new staging texture (CopyResource only enqueues
		// work, it never waits for the GPU). Returns the staging texture, the caller reads it.
		ID3D11Texture2D* queue_copy(ID3D11Texture2D* texture)
		{
			if (texture == nullptr || *game::d3d11_device == nullptr)
			{
				return nullptr;
			}

			D3D11_TEXTURE2D_DESC desc{};
			texture->GetDesc(&desc);

			D3D11_TEXTURE2D_DESC staging_desc = desc;
			staging_desc.Usage = D3D11_USAGE_STAGING;
			staging_desc.BindFlags = 0;
			staging_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
			staging_desc.MiscFlags = 0;
			staging_desc.ArraySize = 1;
			staging_desc.MipLevels = 1;
			staging_desc.SampleDesc.Count = 1;
			staging_desc.SampleDesc.Quality = 0;

			ID3D11Texture2D* staging = nullptr;
			auto* device = *game::d3d11_device;
			if (FAILED(device->CreateTexture2D(&staging_desc, nullptr, &staging)) || !staging)
			{
				return nullptr;
			}

			ID3D11DeviceContext* context = nullptr;
			device->GetImmediateContext(&context);
			if (!context)
			{
				staging->Release();
				return nullptr;
			}

			const auto release_context = gsl::finally([&] { context->Release(); });

			// a multisampled target cannot be copied: resolve it into a single-sample texture first
			ID3D11Texture2D* resolve = nullptr;
			if (desc.SampleDesc.Count > 1)
			{
				auto resolve_desc = staging_desc;
				resolve_desc.Usage = D3D11_USAGE_DEFAULT;
				resolve_desc.CPUAccessFlags = 0;
				if (FAILED(device->CreateTexture2D(&resolve_desc, nullptr, &resolve)) || !resolve)
				{
					staging->Release();
					return nullptr;
				}

				context->ResolveSubresource(resolve, 0, texture, 0, desc.Format);
			}

			const auto release_resolve = gsl::finally([&] { if (resolve) resolve->Release(); });

			context->CopyResource(staging, resolve ? static_cast<ID3D11Resource*>(resolve) : texture);
			return staging;
		}

		// scaled/cropped copy of a texture, as RGBA (see transform above). Blocks until the copy is
		// done - only safe right after a Present, where the GPU has just retired a frame.
		bool capture_texture(ID3D11Texture2D* texture)
		{
			if (texture == nullptr || *game::d3d11_device == nullptr)
			{
				return false;
			}

			D3D11_TEXTURE2D_DESC desc{};
			texture->GetDesc(&desc);

			// HDR / 10 bit formats: not supported, report it instead of writing a broken PNG
			if (!format_supported(desc.Format))
			{
				publish(nlohmann::json{{"error", utils::string::va("unsupported back buffer format %d", desc.Format)}});
				return true;
			}

			ID3D11Texture2D* staging = queue_copy(texture);
			if (!staging)
			{
				return false;
			}

			const auto release_staging = gsl::finally([&] { staging->Release(); });

			ID3D11DeviceContext* context = nullptr;
			(*game::d3d11_device)->GetImmediateContext(&context);
			if (!context)
			{
				return false;
			}

			const auto release_context = gsl::finally([&] { context->Release(); });

			D3D11_MAPPED_SUBRESOURCE mapped{};
			if (FAILED(context->Map(staging, 0, D3D11_MAP_READ, 0, &mapped)))
			{
				return false;
			}

			const auto unmap = gsl::finally([&] { context->Unmap(staging, 0); });

			return publish_pixels(static_cast<const std::uint8_t*>(mapped.pData),
				static_cast<int>(mapped.RowPitch), desc);
		}

		bool capture_swapchain(IDXGISwapChain* swapchain)
		{
			if (swapchain == nullptr || *game::d3d11_device == nullptr)
			{
				return false;
			}

			ID3D11Texture2D* backbuffer = nullptr;
			if (FAILED(swapchain->GetBuffer(0, __uuidof(ID3D11Texture2D), reinterpret_cast<void**>(&backbuffer))) || !backbuffer)
			{
				return false;
			}

			const auto release_buffer = gsl::finally([&] { backbuffer->Release(); });
			return capture_texture(backbuffer);
		}

		// The texture the renderer thread has bound as render target, or null. AddRef'd.
		ID3D11Texture2D* bound_render_target_texture()
		{
			if (*game::d3d11_device == nullptr)
			{
				return nullptr;
			}

			ID3D11DeviceContext* context = nullptr;
			(*game::d3d11_device)->GetImmediateContext(&context);
			if (!context)
			{
				return nullptr;
			}

			const auto release_context = gsl::finally([&] { context->Release(); });

			ID3D11RenderTargetView* target = nullptr;
			context->OMGetRenderTargets(1, &target, nullptr);
			if (!target)
			{
				return nullptr;
			}

			const auto release_target = gsl::finally([&] { target->Release(); });

			ID3D11Resource* resource = nullptr;
			target->GetResource(&resource);
			if (!resource)
			{
				return nullptr;
			}

			const auto release_resource = gsl::finally([&] { resource->Release(); });

			ID3D11Texture2D* texture = nullptr;
			if (FAILED(resource->QueryInterface(__uuidof(ID3D11Texture2D), reinterpret_cast<void**>(&texture))) || !texture)
			{
				return nullptr;
			}

			return texture;
		}

		void take_requested_frame(IDXGISwapChain* swapchain)
		{
			{
				std::lock_guard _(mutex);
				if (!request.pending)
				{
					return;
				}
				request.pending = false;
			}

			if (!capture_swapchain(swapchain))
			{
				publish(nlohmann::json{{"error", "could not copy the frame (device lost or no back buffer)"}});
			}
		}

		void release_pipeline_capture()
		{
			if (pipeline_capture.query)
			{
				pipeline_capture.query->Release();
			}

			if (pipeline_capture.staging)
			{
				pipeline_capture.staging->Release();
			}

			pipeline_capture = {};
		}

		// Phase 1: queue the GPU copy (never waits). The source is the render target the renderer has
		// bound at the end of its frame.
		void begin_pipeline_capture()
		{
			ID3D11Texture2D* texture = bound_render_target_texture();

			if (texture == nullptr)
			{
				publish(nlohmann::json{{"error", "no frame source (no swapchain and no render target)"}});
				return;
			}

			const auto release_texture = gsl::finally([&] { texture->Release(); });

			D3D11_TEXTURE2D_DESC desc{};
			texture->GetDesc(&desc);

			if (!format_supported(desc.Format))
			{
				publish(nlohmann::json{{"error", utils::string::va("unsupported back buffer format %d", desc.Format)}});
				return;
			}

			pipeline_capture.staging = queue_copy(texture);
			pipeline_capture.desc = desc;

			if (pipeline_capture.staging == nullptr)
			{
				publish(nlohmann::json{{"error", "could not copy the frame (device lost or out of memory)"}});
				return;
			}

			// an event query marks the copy; the readback polls it instead of waiting on the GPU
			ID3D11DeviceContext* context = nullptr;
			(*game::d3d11_device)->GetImmediateContext(&context);
			if (!context)
			{
				release_pipeline_capture();
				publish(nlohmann::json{{"error", "no device context for the copy"}});
				return;
			}

			const auto release_context = gsl::finally([&] { context->Release(); });

			D3D11_QUERY_DESC query_desc{};
			query_desc.Query = D3D11_QUERY_EVENT;

			ID3D11Query* query = nullptr;
			if (FAILED((*game::d3d11_device)->CreateQuery(&query_desc, &query)) || query == nullptr)
			{
				release_pipeline_capture();
				publish(nlohmann::json{{"error", "could not create the capture query"}});
				return;
			}

			pipeline_capture.query = query;
			context->End(query);
		}

		// Phase 2: read the copy back without ever blocking the render thread. The main thread
		// waits for this pipeline, so a Map that waits for a frame the driver never retires takes
		// the whole client down (that was the SHOT-1 wedge).
		void try_finish_pipeline_capture()
		{
			if (pipeline_capture.staging == nullptr || pipeline_capture.query == nullptr ||
				*game::d3d11_device == nullptr)
			{
				return;
			}

			ID3D11DeviceContext* context = nullptr;
			(*game::d3d11_device)->GetImmediateContext(&context);
			if (!context)
			{
				release_pipeline_capture();
				publish(nlohmann::json{{"error", "no device context for the readback"}});
				return;
			}

			const auto release_context = gsl::finally([&] { context->Release(); });

			// S_FALSE: the copy is still on the GPU - try again on the next frame. This never waits,
			// so a frame the driver does not retire can not block the renderer (and the main thread
			// that waits for it).
			const auto status = context->GetData(pipeline_capture.query, nullptr, 0, 0);
			if (status == S_FALSE)
			{
				return;
			}

			const auto desc = pipeline_capture.desc;

			if (status != S_OK)
			{
				release_pipeline_capture();
				publish(nlohmann::json{{"error", utils::string::va("could not read the frame back (%08X)",
					static_cast<unsigned>(status))}});
				return;
			}

			D3D11_MAPPED_SUBRESOURCE mapped{};
			const auto hr = context->Map(pipeline_capture.staging, 0, D3D11_MAP_READ, 0, &mapped);

			if (FAILED(hr))
			{
				release_pipeline_capture();
				publish(nlohmann::json{{"error", utils::string::va("could not map the frame (%08X)",
					static_cast<unsigned>(hr))}});
				return;
			}

			const auto* pixels = static_cast<const std::uint8_t*>(mapped.pData);
			const auto row_pitch = static_cast<int>(mapped.RowPitch);

			publish_pixels(pixels, row_pitch, desc);

			context->Unmap(pipeline_capture.staging, 0);
			release_pipeline_capture();
		}

		// Runs on the render thread once per frame, after the engine has submitted the frame (see
		// end_frame_stub); returns immediately when nothing is requested. Never blocks: the copy is
		// queued and its completion is polled with an event query, so a frame the driver never
		// retires can not stall the renderer (the SHOT-1 wedge).
		void renderer_capture_task()
		{
			{
				std::lock_guard _(mutex);
				if (!request.pending)
				{
					release_pipeline_capture();
					capture_active = false;
					return;
				}
			}

			if (!capture_active)
			{
				capture_active = true;
				capture_frames = 0;
			}

			++capture_frames;

			if (pipeline_capture.staging == nullptr)
			{
				begin_pipeline_capture();
				return;
			}

			try_finish_pipeline_capture();
		}

		HRESULT WINAPI present_stub(IDXGISwapChain* swapchain, const UINT sync_interval, const UINT flags)
		{
			++present_calls;

			take_requested_frame(swapchain);
			return present_hook.invoke<HRESULT>(swapchain, sync_interval, flags);
		}

		HRESULT WINAPI present1_stub(IDXGISwapChain1* swapchain, const UINT sync_interval, const UINT flags,
			const DXGI_PRESENT_PARAMETERS* parameters)
		{
			++present_calls;

			take_requested_frame(swapchain);
			return present1_hook.invoke<HRESULT>(swapchain, sync_interval, flags, parameters);
		}

		// True when `address` points into an executable section of a loaded module.
		bool is_executable_address(const void* address)
		{
			if (address == nullptr)
			{
				return false;
			}

			MEMORY_BASIC_INFORMATION info{};
			if (VirtualQuery(address, &info, sizeof(info)) == 0 || info.State != MEM_COMMIT)
			{
				return false;
			}

			const auto protect = info.Protect;
			return (protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)) != 0;
		}

		// Creates a hidden window + swapchain to get the IDXGISwapChain vtable and hooks Present.
		bool install_present_hook()
		{
			WNDCLASSEXA window_class{};
			window_class.cbSize = sizeof(window_class);
			window_class.lpfnWndProc = DefWindowProcA;
			window_class.hInstance = GetModuleHandleA(nullptr);
			window_class.lpszClassName = "mwx_screenshot_window";
			RegisterClassExA(&window_class);

			const auto window = CreateWindowExA(0, window_class.lpszClassName, "mwx", WS_POPUP, 0, 0, 2, 2,
				nullptr, nullptr, window_class.hInstance, nullptr);
			if (!window)
			{
				return false;
			}

			const auto destroy_window = gsl::finally([&]
			{
				if (window)
				{
					DestroyWindow(window);
				}
			});

			DXGI_SWAP_CHAIN_DESC desc{};
			desc.BufferCount = 1;
			desc.BufferDesc.Width = 2;
			desc.BufferDesc.Height = 2;
			desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
			desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
			desc.OutputWindow = window;
			desc.SampleDesc.Count = 1;
			desc.Windowed = TRUE;
			desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;

			ID3D11Device* device = nullptr;
			ID3D11DeviceContext* context = nullptr;
			IDXGISwapChain* swapchain = nullptr;
			D3D_FEATURE_LEVEL level{};

			const auto hr = D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
				D3D11_SDK_VERSION, &desc, &swapchain, &device, &level, &context);
			if (FAILED(hr) || !swapchain)
			{
				console::warn("[screenshot] no D3D11 swapchain for the Present hook (%08X)\n", static_cast<unsigned>(hr));
				if (context) context->Release();
				if (device) device->Release();
				return false;
			}

			const auto release_all = gsl::finally([&]
			{
				swapchain->Release();
				if (context) context->Release();
				if (device) device->Release();
			});

			auto** vtable = *reinterpret_cast<void***>(swapchain);

			// IDXGISwapChain::Present (index 8) exists in every version; Present1 (index 22) only
			// in IDXGISwapChain1 and later. Only hook it when the pointer is real - a dummy or old
			// interface can have fewer entries, and hooking the garbage behind index 22 crashed the
			// game on the first frame.
			present_hook.create(vtable[8], present_stub);

			if (auto* present1 = vtable[22]; is_executable_address(present1))
			{
				present1_hook.create(present1, present1_stub);
			}

			console::info("[screenshot] Present hook installed\n");
			return true;
		}

		void save_command()
		{
			nlohmann::json params = nlohmann::json::object();
			params["path"] = "mwx-screenshots/" + timestamp() + ".png";
			const auto answer = capture(params);
			if (answer.contains("path"))
			{
				console::info("Screenshot saved: %s\n", answer["path"].get<std::string>().data());
			}
			else
			{
				console::error("Screenshot failed: %s\n", answer.value("error", "unknown error").data());
			}
		}
	}

	nlohmann::json capture(const nlohmann::json& params)
	{
		// the MCP call can arrive without arguments (null), treat that as an empty object
		const auto args = params.is_object() ? params : nlohmann::json::object();

		if (!present_hook.get_place())
		{
			return nlohmann::json{{"error", "the screenshot hook is not installed (client only)"}};
		}

		{
			std::lock_guard _(mutex);
			request = {};
			request.pending = true;
			request.scale = args.value("scale", 1.0);
			request.path = args.value("path", "");

			if (args.contains("region") && args["region"].is_object())
			{
				const auto& region = args["region"];
				request.has_region = true;
				request.x = region.value("x", 0);
				request.y = region.value("y", 0);
				request.width = region.value("width", 0);
				request.height = region.value("height", 0);
			}

			result = {};
			result_ready = false;
		}

		// The renderer-pipeline task (installed below) queues the copy and polls the readback; it
		// never blocks, so this can not wedge the client. If no frame can be captured within the
		// hard timeout, return an error instead of hanging (the request is dropped and the staging
		// copy released on the next renderer frame).
		std::unique_lock lock(mutex);
		if (!cv.wait_for(lock, std::chrono::seconds(5), [] { return result_ready; }))
		{
			request.pending = false;
			return nlohmann::json{{"error", utils::string::va(
				"timeout: no frame could be captured within 5 s (present calls: %u, renderer frames: %u)",
				present_calls.load(), capture_frames)}};
		}

		return result;
	}

	class component final : public component_interface
	{
	public:
		void post_unpack() override
		{
			if (game::environment::is_dedi())
			{
				return;
			}




			// the vtable hook needs a D3D11 device, which exists once the renderer is up
			scheduler::once([]{
				if (game::environment::is_dedi())
				{
					return;
				}
				if (!install_present_hook())
				{
					console::warn("[screenshot] frame capture is not available\n");
				}
			}, scheduler::pipeline::renderer, 5s);

			// the capture is driven from the renderer pipeline (returns immediately when nothing is
			// pending), so a capture never blocks on a frame that is not presented
			scheduler::loop([] { renderer_capture_task(); }, scheduler::pipeline::renderer);

			scheduler::once([]
			{
				command::add("screenshot", [] { save_command(); });

				// F12, if it is not bound to something else
				if (game::playerKeys[0].keys[VK_F12].binding == 0)
				{
					command::execute("bind F12 screenshot", false);
					console::info("[screenshot] bound to F12\n");
				}
			}, scheduler::pipeline::main);
		}

		void pre_destroy() override
		{
			present_hook.clear();
			present1_hook.clear();
			cv.notify_all();
		}
	};
}

REGISTER_COMPONENT(screenshot::component)
