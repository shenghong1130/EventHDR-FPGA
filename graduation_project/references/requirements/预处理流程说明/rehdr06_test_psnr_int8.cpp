#include "nrt/nrt.hpp"
#include <opencv2/opencv.hpp>
#include <iostream>
#include <fstream>
#include <vector>
#include <memory>
#include <cstring>
#include <filesystem>
#include <string>
#include <exception>
#include <algorithm>
#include <numeric>
#include <utility>
#include <chrono>
#include <cmath>
#include <iomanip>

using namespace std;
using namespace cps;
using namespace cv;
namespace fs = std::filesystem;

const string MODEL_BIN_PATH = "../nrt63.bin";
const string MODEL_PARAM_PATH = "../nrt63.param";

const string TEST_LDR_DIR = "../dataset/val/LDR/9c";
const string TEST_EVENT_DIR = "../dataset/val/event/9c";
const string TEST_HDR_DIR = "../dataset/val/HDR/9c";
const string OUTPUT_DIR = "../test_results_fusion";

const int INPUT_HEIGHT = 600;
const int INPUT_WIDTH = 800;

const int MAX_TEST_SAMPLES = 10;

const float LDR_SCALE = 0.003921568859368563f;
const int LDR_ZP = 0;
const float EVENT_SCALE = 0.007874015718698502f;
const int EVENT_ZP = 0;
const float OUTPUT_SCALE = 0.00111907f;
const int OUTPUT_ZP = 0;

struct TimeStats {
    double model_load = 0;
    double model_init = 0;
    double dir_scan = 0;
    double dir_sort = 0;
    double dir_create = 0;
    double warmup = 0;
    
    double ldr_open = 0;
    double ldr_read_decode = 0;
    double ldr_resize = 0;
    double ldr_cvt_color = 0;
    double ldr_normalize = 0;
    double ldr_gamma = 0;
    double ldr_quant = 0;
    double ldr_mem_alloc = 0;
    
    double event_open = 0;
    double event_parse_magic = 0;
    double event_parse_header = 0;
    double event_calc_size = 0;
    double event_mem_alloc = 0;
    double event_read_data = 0;
    double event_close = 0;
    double event_format_detect = 0;
    double event_format_convert = 0;
    double event_find_minmax = 0;
    double event_normalize = 0;
    double event_quant = 0;
    
    double input_mem_alloc = 0;
    double input_copy_ldr = 0;
    double input_copy_event = 0;
    
    double npu_set_input_0 = 0;
    double npu_set_input_1 = 0;
    double npu_infer = 0;
    
    double output_get_data = 0;
    double output_mem_alloc = 0;
    double output_dequant = 0;
    
    double hdr_gt_open = 0;
    double hdr_gt_read_decode = 0;
    double hdr_gt_cvt_color = 0;
    double hdr_gt_resize = 0;
    double hdr_gt_mem_alloc = 0;
    double hdr_gt_copy = 0;
    double hdr_gt_find_minmax = 0;
    double hdr_gt_normalize = 0;
    
    double save_mem_alloc = 0;
    double save_cvt_color = 0;
    double save_write = 0;
    
    double calc_psnr_find_max = 0;
    double calc_psnr_compute = 0;
    double calc_ssim_prepare = 0;
    double calc_ssim_gaussian = 0;
    double calc_ssim_filter = 0;
    double calc_ssim_compute = 0;
    
    double e2e = 0;
};

static size_t getTensorBytes(const cps::Tensor& tensor) {
    auto shape = tensor.shape();
    size_t elements = 1;
    int ndims = shape.dim();
    for (int i = 0; i < ndims; i++) {
        elements *= shape.dim(i);
    }
    if (tensor.dtype() == cps::DataType::INT8) return elements * sizeof(int8_t);
    else if (tensor.dtype() == cps::DataType::UINT8) return elements * sizeof(uint8_t);
    else return elements * sizeof(float);
}

float calculate_ssim(const vector<float>& img1, const vector<float>& img2, int size, TimeStats& ts) {
    if (size <= 0) return 0.0f;
    
    int width = INPUT_WIDTH;
    int height = INPUT_HEIGHT;
    
    auto t = chrono::high_resolution_clock::now();
    cv::Mat mat1(height, width, CV_32FC3, const_cast<float*>(img1.data()));
    cv::Mat mat2(height, width, CV_32FC3, const_cast<float*>(img2.data()));
    
    float max_val = 0.0f;
    for (int i = 0; i < size; i++) {
        max_val = max(max_val, max(fabs(img1[i]), fabs(img2[i])));
    }
    
    float C1 = pow(0.01f * max_val, 2);
    float C2 = pow(0.03f * max_val, 2);
    ts.calc_ssim_prepare = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    
    t = chrono::high_resolution_clock::now();
    cv::Mat kernel = cv::getGaussianKernel(11, 1.5, CV_32F);
    cv::Mat window = kernel * kernel.t();
    ts.calc_ssim_gaussian = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    
    t = chrono::high_resolution_clock::now();
    cv::Mat img1_64f, img2_64f;
    mat1.convertTo(img1_64f, CV_64F);
    mat2.convertTo(img2_64f, CV_64F);
    
    vector<cv::Mat> chs1, chs2;
    cv::split(img1_64f, chs1);
    cv::split(img2_64f, chs2);
    
    double total_ssim = 0.0;
    int valid_channels = 0;
    
    for (int c = 0; c < 3; c++) {
        cv::Mat ch1 = chs1[c];
        cv::Mat ch2 = chs2[c];
        
        cv::Mat mu1, mu2;
        cv::filter2D(ch1, mu1, CV_64F, window);
        cv::filter2D(ch2, mu2, CV_64F, window);
        
        cv::Mat mu1_cropped = mu1(cv::Rect(5, 5, width - 10, height - 10));
        cv::Mat mu2_cropped = mu2(cv::Rect(5, 5, width - 10, height - 10));
        
        cv::Mat mu1_sq = mu1_cropped.mul(mu1_cropped);
        cv::Mat mu2_sq = mu2_cropped.mul(mu2_cropped);
        cv::Mat mu1_mu2 = mu1_cropped.mul(mu2_cropped);
        
        cv::Mat sigma1_sq, sigma2_sq, sigma12;
        cv::Mat ch1_sq = ch1.mul(ch1);
        cv::Mat ch2_sq = ch2.mul(ch2);
        cv::Mat ch1_ch2 = ch1.mul(ch2);
        
        cv::filter2D(ch1_sq, sigma1_sq, CV_64F, window);
        cv::filter2D(ch2_sq, sigma2_sq, CV_64F, window);
        cv::filter2D(ch1_ch2, sigma12, CV_64F, window);
        
        cv::Mat sigma1_sq_cropped = sigma1_sq(cv::Rect(5, 5, width - 10, height - 10));
        cv::Mat sigma2_sq_cropped = sigma2_sq(cv::Rect(5, 5, width - 10, height - 10));
        cv::Mat sigma12_cropped = sigma12(cv::Rect(5, 5, width - 10, height - 10));
        
        sigma1_sq = sigma1_sq_cropped - mu1_sq;
        sigma2_sq = sigma2_sq_cropped - mu2_sq;
        sigma12 = sigma12_cropped - mu1_mu2;
    }
    ts.calc_ssim_filter = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    
    t = chrono::high_resolution_clock::now();
    for (int c = 0; c < 3; c++) {
        cv::Mat ch1 = chs1[c];
        cv::Mat ch2 = chs2[c];
        
        cv::Mat mu1, mu2;
        cv::filter2D(ch1, mu1, CV_64F, window);
        cv::filter2D(ch2, mu2, CV_64F, window);
        
        cv::Mat mu1_cropped = mu1(cv::Rect(5, 5, width - 10, height - 10));
        cv::Mat mu2_cropped = mu2(cv::Rect(5, 5, width - 10, height - 10));
        
        cv::Mat mu1_sq = mu1_cropped.mul(mu1_cropped);
        cv::Mat mu2_sq = mu2_cropped.mul(mu2_cropped);
        cv::Mat mu1_mu2 = mu1_cropped.mul(mu2_cropped);
        
        cv::Mat sigma1_sq, sigma2_sq, sigma12;
        cv::Mat ch1_sq = ch1.mul(ch1);
        cv::Mat ch2_sq = ch2.mul(ch2);
        cv::Mat ch1_ch2 = ch1.mul(ch2);
        
        cv::filter2D(ch1_sq, sigma1_sq, CV_64F, window);
        cv::filter2D(ch2_sq, sigma2_sq, CV_64F, window);
        cv::filter2D(ch1_ch2, sigma12, CV_64F, window);
        
        cv::Mat sigma1_sq_cropped = sigma1_sq(cv::Rect(5, 5, width - 10, height - 10));
        cv::Mat sigma2_sq_cropped = sigma2_sq(cv::Rect(5, 5, width - 10, height - 10));
        cv::Mat sigma12_cropped = sigma12(cv::Rect(5, 5, width - 10, height - 10));
        
        sigma1_sq = sigma1_sq_cropped - mu1_sq;
        sigma2_sq = sigma2_sq_cropped - mu2_sq;
        sigma12 = sigma12_cropped - mu1_mu2;
        
        cv::Mat numerator = (2 * mu1_mu2 + C1).mul(2 * sigma12 + C2);
        cv::Mat denominator = (mu1_sq + mu2_sq + C1).mul(sigma1_sq + sigma2_sq + C2);
        
        cv::Mat ssim_map;
        cv::divide(numerator, denominator, ssim_map);
        
        total_ssim += cv::mean(ssim_map)[0];
        valid_channels++;
    }
    ts.calc_ssim_compute = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    
    if (valid_channels == 0) return 0.0f;
    
    float result = static_cast<float>(total_ssim / valid_channels);
    return max(0.0f, min(1.0f, result));
}

float calculate_psnr(const vector<float>& img1, const vector<float>& img2, int size, TimeStats& ts) {
    if (size <= 0) return 0.0f;
    
    auto t = chrono::high_resolution_clock::now();
    float max_val = max(*max_element(img1.begin(), img1.end()), 
                        *max_element(img2.begin(), img2.end()));
    ts.calc_psnr_find_max = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    
    t = chrono::high_resolution_clock::now();
    float mse = 0;
    int valid = 0;
    for (int i = 0; i < size; i++) {
        if (isnan(img1[i]) || isnan(img2[i]) || isinf(img1[i]) || isinf(img2[i])) continue;
        float d = img1[i] - img2[i];
        mse += d*d; valid++;
    }
    if (valid == 0) return 0.0f;
    mse /= valid;
    if (mse == 0) return 100.0f;
    ts.calc_psnr_compute = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    
    return 10.0f * log10((max_val*max_val)/mse);
}

bool read_ldr_bmp_quant(const string& path, vector<uint8_t>& data, TimeStats& ts) {
    auto t0 = chrono::high_resolution_clock::now();
    cv::Mat img = cv::imread(path, cv::IMREAD_COLOR);
    auto t1 = chrono::high_resolution_clock::now();
    ts.ldr_open = chrono::duration<double, milli>(t1 - t0).count();
    
    if (img.empty()) {
        cerr << "[ERROR] Failed to read LDR image: " << path << endl;
        return false;
    }
    
    ts.ldr_read_decode = ts.ldr_open;
    
    if (img.rows != INPUT_HEIGHT || img.cols != INPUT_WIDTH) {
        auto t = chrono::high_resolution_clock::now();
        cv::resize(img, img, cv::Size(INPUT_WIDTH, INPUT_HEIGHT));
        ts.ldr_resize = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
    }
    
    auto t2 = chrono::high_resolution_clock::now();
    cv::cvtColor(img, img, COLOR_BGR2RGB);
    ts.ldr_cvt_color = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t2).count();
    
    auto t3 = chrono::high_resolution_clock::now();
    img.convertTo(img, CV_32F, 1.0f/255.0f);
    ts.ldr_normalize = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t3).count();
    
    auto t4 = chrono::high_resolution_clock::now();
    for (int i = 0; i < img.rows; i++) {
        for (int j = 0; j < img.cols; j++) {
            cv::Vec3f& pixel = img.at<cv::Vec3f>(i, j);
            pixel[0] = pow(pixel[0], 2.2f);
            pixel[1] = pow(pixel[1], 2.2f);
            pixel[2] = pow(pixel[2], 2.2f);
        }
    }
    ts.ldr_gamma = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t4).count();
    
    auto t5 = chrono::high_resolution_clock::now();
    data.resize(INPUT_HEIGHT * INPUT_WIDTH * 3);
    ts.ldr_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t5).count();
    
    auto t6 = chrono::high_resolution_clock::now();
    int idx = 0;
    for (int i = 0; i < img.rows; i++) {
        for (int j = 0; j < img.cols; j++) {
            cv::Vec3f pixel = img.at<cv::Vec3f>(i, j);
            data[idx++] = static_cast<uint8_t>(max(0, min(255, static_cast<int>(pixel[0] / LDR_SCALE + LDR_ZP + 0.5f))));
            data[idx++] = static_cast<uint8_t>(max(0, min(255, static_cast<int>(pixel[1] / LDR_SCALE + LDR_ZP + 0.5f))));
            data[idx++] = static_cast<uint8_t>(max(0, min(255, static_cast<int>(pixel[2] / LDR_SCALE + LDR_ZP + 0.5f))));
        }
    }
    ts.ldr_quant = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t6).count();
    
    return true;
}

bool read_event_npy_quant(const string& path, vector<int8_t>& data, TimeStats& ts) {
    auto t0 = chrono::high_resolution_clock::now();
    ifstream file(path, ios::binary);
    auto t1 = chrono::high_resolution_clock::now();
    ts.event_open = chrono::duration<double, milli>(t1 - t0).count();
    
    if (!file.is_open()) {
        cerr << "[ERROR] Failed to open Event file: " << path << endl;
        return false;
    }
    
    auto t2 = chrono::high_resolution_clock::now();
    char magic[6]; file.read(magic, 6);
    ts.event_parse_magic = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t2).count();
    
    auto t3 = chrono::high_resolution_clock::now();
    char ver[2]; file.read(ver, 2);
    uint16_t hdr_len; file.read((char*)&hdr_len, 2);
    ts.event_parse_header = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t3).count();
    
    auto t4 = chrono::high_resolution_clock::now();
    file.seekg(0, ios::end);
    streamoff fsize = file.tellg();
    streamoff data_bytes = fsize - static_cast<streamoff>(10 + hdr_len);
    size_t data_size = static_cast<size_t>(data_bytes) / sizeof(float);
    file.seekg(10 + hdr_len, ios::beg);
    ts.event_calc_size = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t4).count();
    
    auto t5 = chrono::high_resolution_clock::now();
    vector<float> raw_data(data_size);
    ts.event_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t5).count();
    
    auto t6 = chrono::high_resolution_clock::now();
    file.read((char*)raw_data.data(), data_size * sizeof(float));
    ts.event_read_data = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t6).count();
    
    auto t7 = chrono::high_resolution_clock::now();
    file.close();
    ts.event_close = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t7).count();
    
    size_t expected_chw = 5 * INPUT_HEIGHT * INPUT_WIDTH;
    size_t expected_hwc = INPUT_HEIGHT * INPUT_WIDTH * 5;
    
    auto t8 = chrono::high_resolution_clock::now();
    bool is_chw = (data_size == expected_chw);
    bool is_hwc = (data_size == expected_hwc);
    ts.event_format_detect = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t8).count();
    
    auto t9 = chrono::high_resolution_clock::now();
    vector<float> hwc_data;
    if (is_chw) {
        hwc_data.resize(expected_hwc);
        for (int c = 0; c < 5; c++) {
            for (int h = 0; h < INPUT_HEIGHT; h++) {
                for (int w = 0; w < INPUT_WIDTH; w++) {
                    int src_idx = c * INPUT_HEIGHT * INPUT_WIDTH + h * INPUT_WIDTH + w;
                    int dst_idx = (h * INPUT_WIDTH + w) * 5 + c;
                    hwc_data[dst_idx] = raw_data[src_idx];
                }
            }
        }
    } else if (is_hwc) {
        hwc_data = raw_data;
    } else {
        cerr << "[ERROR] Event data size mismatch: " << data_size 
             << ", expected " << expected_chw << " or " << expected_hwc << endl;
        return false;
    }
    ts.event_format_convert = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t9).count();
    
    auto t10 = chrono::high_resolution_clock::now();
    float raw_event_min = *min_element(hwc_data.begin(), hwc_data.end());
    float raw_event_max = *max_element(hwc_data.begin(), hwc_data.end());
    float abs_max = max(abs(raw_event_min), abs(raw_event_max));
    ts.event_find_minmax = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t10).count();
    
    auto t11 = chrono::high_resolution_clock::now();
    if (abs_max > 0) {
        for (float& val : hwc_data) {
            val = val / abs_max;
        }
    }
    ts.event_normalize = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t11).count();
    
    auto t12 = chrono::high_resolution_clock::now();
    data.resize(INPUT_HEIGHT * INPUT_WIDTH * 5);
    for (size_t i = 0; i < hwc_data.size(); i++) {
        data[i] = static_cast<int8_t>(max(-128, min(127, static_cast<int>(hwc_data[i] / EVENT_SCALE + EVENT_ZP + 0.5f))));
    }
    ts.event_quant = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t12).count();
    
    return true;
}

void print_time_stats(const TimeStats& ts) {
    cout << "\n  [详细时间分析]:" << endl;
    
    cout << "\n  === 系统初始化 ===" << endl;
    cout << "    模型加载:         " << fixed << setprecision(3) << ts.model_load << " ms" << endl;
    cout << "    模型初始化:       " << fixed << setprecision(3) << ts.model_init << " ms" << endl;
    cout << "    目录扫描:         " << fixed << setprecision(3) << ts.dir_scan << " ms" << endl;
    cout << "    文件排序:         " << fixed << setprecision(3) << ts.dir_sort << " ms" << endl;
    cout << "    创建输出目录:     " << fixed << setprecision(3) << ts.dir_create << " ms" << endl;
    cout << "    预热推理:         " << fixed << setprecision(3) << ts.warmup << " ms" << endl;
    double init_total = ts.model_load + ts.model_init + ts.dir_scan + ts.dir_sort + ts.dir_create + ts.warmup;
    cout << "    初始化总耗时:     " << fixed << setprecision(3) << init_total << " ms" << endl;
    
    cout << "\n  === LDR处理 ===" << endl;
    cout << "    文件打开:        " << fixed << setprecision(3) << ts.ldr_open << " ms" << endl;
    cout << "    解码读取:        " << fixed << setprecision(3) << ts.ldr_read_decode << " ms" << endl;
    cout << "    尺寸调整:        " << fixed << setprecision(3) << ts.ldr_resize << " ms" << endl;
    cout << "    色彩转换(BGR2RGB): " << fixed << setprecision(3) << ts.ldr_cvt_color << " ms" << endl;
    cout << "    归一化(255):     " << fixed << setprecision(3) << ts.ldr_normalize << " ms" << endl;
    cout << "    Gamma校正(pow):  " << fixed << setprecision(3) << ts.ldr_gamma << " ms" << endl;
    cout << "    内存分配:        " << fixed << setprecision(3) << ts.ldr_mem_alloc << " ms" << endl;
    cout << "    量化(int8):      " << fixed << setprecision(3) << ts.ldr_quant << " ms" << endl;
    double ldr_total = ts.ldr_open + ts.ldr_read_decode + ts.ldr_resize + ts.ldr_cvt_color + 
                       ts.ldr_normalize + ts.ldr_gamma + ts.ldr_mem_alloc + ts.ldr_quant;
    cout << "    LDR总耗时:       " << fixed << setprecision(3) << ldr_total << " ms" << endl;
    
    cout << "\n  === Event处理 ===" << endl;
    cout << "    文件打开:        " << fixed << setprecision(3) << ts.event_open << " ms" << endl;
    cout << "    解析Magic:       " << fixed << setprecision(3) << ts.event_parse_magic << " ms" << endl;
    cout << "    解析Header:      " << fixed << setprecision(3) << ts.event_parse_header << " ms" << endl;
    cout << "    计算数据大小:    " << fixed << setprecision(3) << ts.event_calc_size << " ms" << endl;
    cout << "    内存分配:        " << fixed << setprecision(3) << ts.event_mem_alloc << " ms" << endl;
    cout << "    读取数据:        " << fixed << setprecision(3) << ts.event_read_data << " ms" << endl;
    cout << "    文件关闭:        " << fixed << setprecision(3) << ts.event_close << " ms" << endl;
    cout << "    格式检测:        " << fixed << setprecision(3) << ts.event_format_detect << " ms" << endl;
    cout << "    格式转换(CHW->HWC): " << fixed << setprecision(3) << ts.event_format_convert << " ms" << endl;
    cout << "    查找MinMax:      " << fixed << setprecision(3) << ts.event_find_minmax << " ms" << endl;
    cout << "    归一化:          " << fixed << setprecision(3) << ts.event_normalize << " ms" << endl;
    cout << "    量化(int8):      " << fixed << setprecision(3) << ts.event_quant << " ms" << endl;
    double event_total = ts.event_open + ts.event_parse_magic + ts.event_parse_header + ts.event_calc_size +
                         ts.event_mem_alloc + ts.event_read_data + ts.event_close + ts.event_format_detect +
                         ts.event_format_convert + ts.event_find_minmax + ts.event_normalize + ts.event_quant;
    cout << "    Event总耗时:     " << fixed << setprecision(3) << event_total << " ms" << endl;
    
    cout << "\n  === 输入准备 ===" << endl;
    cout << "    内存分配:        " << fixed << setprecision(3) << ts.input_mem_alloc << " ms" << endl;
    cout << "    LDR数据拷贝:     " << fixed << setprecision(3) << ts.input_copy_ldr << " ms" << endl;
    cout << "    Event数据拷贝:   " << fixed << setprecision(3) << ts.input_copy_event << " ms" << endl;
    double input_total = ts.input_mem_alloc + ts.input_copy_ldr + ts.input_copy_event;
    cout << "    输入准备总耗时:   " << fixed << setprecision(3) << input_total << " ms" << endl;
    
    cout << "\n  === NPU推理 ===" << endl;
    cout << "    设置输入0:       " << fixed << setprecision(3) << ts.npu_set_input_0 << " ms" << endl;
    cout << "    设置输入1:       " << fixed << setprecision(3) << ts.npu_set_input_1 << " ms" << endl;
    cout << "    推理执行:        " << fixed << setprecision(3) << ts.npu_infer << " ms" << endl;
    double npu_total = ts.npu_set_input_0 + ts.npu_set_input_1 + ts.npu_infer;
    cout << "    NPU总耗时:       " << fixed << setprecision(3) << npu_total << " ms" << endl;
    
    cout << "\n  === 输出处理 ===" << endl;
    cout << "    获取输出数据:    " << fixed << setprecision(3) << ts.output_get_data << " ms" << endl;
    cout << "    内存分配:        " << fixed << setprecision(3) << ts.output_mem_alloc << " ms" << endl;
    cout << "    反量化(fp32):    " << fixed << setprecision(3) << ts.output_dequant << " ms" << endl;
    double output_total = ts.output_get_data + ts.output_mem_alloc + ts.output_dequant;
    cout << "    输出处理总耗时:   " << fixed << setprecision(3) << output_total << " ms" << endl;
    
    cout << "\n  === GT处理 ===" << endl;
    cout << "    文件打开:        " << fixed << setprecision(3) << ts.hdr_gt_open << " ms" << endl;
    cout << "    解码读取:        " << fixed << setprecision(3) << ts.hdr_gt_read_decode << " ms" << endl;
    cout << "    色彩转换(BGR2RGB): " << fixed << setprecision(3) << ts.hdr_gt_cvt_color << " ms" << endl;
    cout << "    尺寸调整:        " << fixed << setprecision(3) << ts.hdr_gt_resize << " ms" << endl;
    cout << "    内存分配:        " << fixed << setprecision(3) << ts.hdr_gt_mem_alloc << " ms" << endl;
    cout << "    数据拷贝:        " << fixed << setprecision(3) << ts.hdr_gt_copy << " ms" << endl;
    cout << "    查找MinMax:      " << fixed << setprecision(3) << ts.hdr_gt_find_minmax << " ms" << endl;
    cout << "    归一化:          " << fixed << setprecision(3) << ts.hdr_gt_normalize << " ms" << endl;
    double gt_total = ts.hdr_gt_open + ts.hdr_gt_read_decode + ts.hdr_gt_cvt_color + ts.hdr_gt_resize +
                      ts.hdr_gt_mem_alloc + ts.hdr_gt_copy + ts.hdr_gt_find_minmax + ts.hdr_gt_normalize;
    cout << "    GT处理总耗时:    " << fixed << setprecision(3) << gt_total << " ms" << endl;
    
    cout << "\n  === 保存HDR ===" << endl;
    cout << "    内存分配:        " << fixed << setprecision(3) << ts.save_mem_alloc << " ms" << endl;
    cout << "    色彩转换(RGB2BGR): " << fixed << setprecision(3) << ts.save_cvt_color << " ms" << endl;
    cout << "    写入文件:        " << fixed << setprecision(3) << ts.save_write << " ms" << endl;
    double save_total = ts.save_mem_alloc + ts.save_cvt_color + ts.save_write;
    cout << "    保存总耗时:      " << fixed << setprecision(3) << save_total << " ms" << endl;
    
    cout << "\n  === 评估计算 ===" << endl;
    cout << "    PSNR-找最大值:   " << fixed << setprecision(3) << ts.calc_psnr_find_max << " ms" << endl;
    cout << "    PSNR-计算MSE:    " << fixed << setprecision(3) << ts.calc_psnr_compute << " ms" << endl;
    cout << "    SSIM-准备数据:   " << fixed << setprecision(3) << ts.calc_ssim_prepare << " ms" << endl;
    cout << "    SSIM-高斯核:     " << fixed << setprecision(3) << ts.calc_ssim_gaussian << " ms" << endl;
    cout << "    SSIM-滤波:       " << fixed << setprecision(3) << ts.calc_ssim_filter << " ms" << endl;
    cout << "    SSIM-计算:       " << fixed << setprecision(3) << ts.calc_ssim_compute << " ms" << endl;
    double calc_total = ts.calc_psnr_find_max + ts.calc_psnr_compute + ts.calc_ssim_prepare +
                        ts.calc_ssim_gaussian + ts.calc_ssim_filter + ts.calc_ssim_compute;
    cout << "    评估总耗时:      " << fixed << setprecision(3) << calc_total << " ms" << endl;
    
    cout << "\n  === 端到端 ===" << endl;
    cout << "    端到端总延迟:    " << fixed << setprecision(3) << ts.e2e << " ms" << endl;
    
    double all_total = ldr_total + event_total + input_total + npu_total + output_total + gt_total + save_total + calc_total;
    cout << "\n  [耗时占比分析]:" << endl;
    cout << "    LDR处理:         " << fixed << setprecision(2) << (ldr_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << ldr_total << " ms)" << endl;
    cout << "    Event处理:       " << fixed << setprecision(2) << (event_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << event_total << " ms)" << endl;
    cout << "    输入准备:        " << fixed << setprecision(2) << (input_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << input_total << " ms)" << endl;
    cout << "    NPU推理:         " << fixed << setprecision(2) << (npu_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << npu_total << " ms)" << endl;
    cout << "    输出处理:        " << fixed << setprecision(2) << (output_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << output_total << " ms)" << endl;
    cout << "    GT处理:          " << fixed << setprecision(2) << (gt_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << gt_total << " ms)" << endl;
    cout << "    保存HDR:         " << fixed << setprecision(2) << (save_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << save_total << " ms)" << endl;
    cout << "    评估计算:        " << fixed << setprecision(2) << (calc_total / ts.e2e * 100) << "% (" << fixed << setprecision(3) << calc_total << " ms)" << endl;
}

int main() {
    cout << "==============================================" << endl;
    cout << "REHDR-06 板卡PSNR/SSIM测试 (int8输入)" << endl;
    cout << "==============================================" << endl;
    cout << "模型: " << MODEL_PARAM_PATH << endl;
    cout << "分辨率: " << INPUT_WIDTH << " x " << INPUT_HEIGHT << endl;
    cout << "测试样本数: " << MAX_TEST_SAMPLES << endl;
    cout << "==============================================" << endl;
    
    try {
        TimeStats total_ts;
        
        cout << "\n[1/4] 加载模型..." << endl;
        auto t_model_load = chrono::high_resolution_clock::now();
        cps::Net net(MODEL_PARAM_PATH.c_str(), MODEL_BIN_PATH.c_str());
        net.getRunConfig()->setNpuId(0);
        total_ts.model_load = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t_model_load).count();
        
        auto t_model_init = chrono::high_resolution_clock::now();
        int input_num = net.inputNum();
        int output_num = net.outputNum();
        
        cout << "  输入数量: " << input_num << endl;
        for (int i = 0; i < input_num; i++) {
            auto shape = net.inputShape(i);
            auto dtype = net.inputDtype(i);
            string dtype_str = (dtype == cps::DataType::INT8) ? "INT8" : 
                               (dtype == cps::DataType::UINT8) ? "UINT8" : "FLOAT";
            cout << "    [" << i << "] " << net.inputName(i) 
                 << ": [" << shape.dim(0) << ", " << shape.dim(1) << ", " << shape.dim(2) << "] "
                 << dtype_str << endl;
        }
        
        cout << "  输出数量: " << output_num << endl;
        for (int i = 0; i < output_num; i++) {
            auto shape = net.outputShape(i);
            auto dtype = net.outputDtype(i);
            string dtype_str = (dtype == cps::DataType::INT8) ? "INT8" : 
                               (dtype == cps::DataType::UINT8) ? "UINT8" : "FLOAT";
            cout << "    [" << i << "] " << net.outputName(i) 
                 << ": [" << shape.dim(0) << ", " << shape.dim(1) << ", " << shape.dim(2) << "] "
                 << dtype_str << endl;
        }
        
        vector<cps::Tensor> input_tensors(input_num);
        for (int i = 0; i < input_num; i++) {
            input_tensors[i] = cps::Tensor(net.inputShape(i), net.inputDtype(i));
        }
        
        auto extractor = make_unique<cps::Extractor>(&net);
        total_ts.model_init = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t_model_init).count();
        
        cout << "\n[2/4] 准备数据..." << endl;
        auto t_dir_scan = chrono::high_resolution_clock::now();
        vector<string> ldr_files;
        for (const auto& e : fs::directory_iterator(TEST_LDR_DIR)) {
            if (e.path().extension() == ".bmp") ldr_files.push_back(e.path().filename().string());
        }
        total_ts.dir_scan = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t_dir_scan).count();
        
        auto t_dir_sort = chrono::high_resolution_clock::now();
        sort(ldr_files.begin(), ldr_files.end());
        total_ts.dir_sort = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t_dir_sort).count();
        
        auto t_dir_create = chrono::high_resolution_clock::now();
        fs::create_directories(OUTPUT_DIR);
        total_ts.dir_create = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t_dir_create).count();
        
        cout << "  发现 " << ldr_files.size() << " 张LDR图像" << endl;
        
        cout << "\n[3/4] 预热推理..." << endl;
        auto t_warmup = chrono::high_resolution_clock::now();
        vector<uint8_t> warm_ldr(INPUT_HEIGHT * INPUT_WIDTH * 3, 128);
        vector<int8_t> warm_event(INPUT_HEIGHT * INPUT_WIDTH * 5, 0);
        memcpy(input_tensors[0].data(), warm_ldr.data(), getTensorBytes(input_tensors[0]));
        memcpy(input_tensors[1].data(), warm_event.data(), getTensorBytes(input_tensors[1]));
        for (int i = 0; i < 3; i++) {
            extractor->input(net.inputName(0), input_tensors[0]);
            extractor->input(net.inputName(1), input_tensors[1]);
            extractor->extract();
        }
        total_ts.warmup = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t_warmup).count();
        cout << "  预热完成" << endl;
        
        cout << "\n[4/4] 测试PSNR/SSIM..." << endl;
        
        float total_psnr = 0, total_ssim = 0;
        int processed_count = 0;
        
        int test_limit = (MAX_TEST_SAMPLES > 0) ? min(MAX_TEST_SAMPLES, (int)ldr_files.size()) : ldr_files.size();
        
        for (size_t i = 0; i < test_limit; i++) {
            string base = ldr_files[i].substr(0, ldr_files[i].find_last_of('.'));
            cout << "\n--- " << (i + 1) << "/" << test_limit << " [" << base << "] ---" << endl;
            
            TimeStats ts;
            auto e2e_start = chrono::high_resolution_clock::now();
            
            vector<uint8_t> ldr_quant;
            vector<int8_t> event_quant;
            
            if (!read_ldr_bmp_quant(TEST_LDR_DIR + "/" + ldr_files[i], ldr_quant, ts)) continue;
            if (!read_event_npy_quant(TEST_EVENT_DIR + "/" + base + ".npy", event_quant, ts)) continue;
            
            auto t = chrono::high_resolution_clock::now();
            memcpy(input_tensors[0].data(), ldr_quant.data(), getTensorBytes(input_tensors[0]));
            ts.input_copy_ldr = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            memcpy(input_tensors[1].data(), event_quant.data(), getTensorBytes(input_tensors[1]));
            ts.input_copy_event = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            extractor->input(net.inputName(0), input_tensors[0]);
            ts.npu_set_input_0 = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            extractor->input(net.inputName(1), input_tensors[1]);
            ts.npu_set_input_1 = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            auto outputs = extractor->extract();
            ts.npu_infer = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            size_t out_bytes = getTensorBytes(outputs[0]);
            ts.output_get_data = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            vector<float> out_float;
            
            if (outputs[0].dtype() == cps::DataType::UINT8) {
                vector<uint8_t> out_uint8(out_bytes / sizeof(uint8_t));
                ts.output_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                memcpy(out_uint8.data(), outputs[0].data(), out_bytes);
                out_float.resize(out_uint8.size());
                for (size_t j = 0; j < out_uint8.size(); j++) {
                    out_float[j] = static_cast<float>(out_uint8[j] - OUTPUT_ZP) * OUTPUT_SCALE;
                }
                ts.output_dequant = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            } else if (outputs[0].dtype() == cps::DataType::INT8) {
                vector<int8_t> out_int8(out_bytes / sizeof(int8_t));
                ts.output_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                memcpy(out_int8.data(), outputs[0].data(), out_bytes);
                out_float.resize(out_int8.size());
                for (size_t j = 0; j < out_int8.size(); j++) {
                    out_float[j] = static_cast<float>(out_int8[j] - OUTPUT_ZP) * OUTPUT_SCALE;
                }
                ts.output_dequant = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            } else {
                out_float.resize(out_bytes / sizeof(float));
                ts.output_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                memcpy(out_float.data(), outputs[0].data(), out_bytes);
                ts.output_dequant = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            }
            
            t = chrono::high_resolution_clock::now();
            cv::Mat out_mat(INPUT_HEIGHT, INPUT_WIDTH, CV_32FC3, out_float.data());
            ts.save_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            cv::cvtColor(out_mat, out_mat, COLOR_RGB2BGR);
            ts.save_cvt_color = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            t = chrono::high_resolution_clock::now();
            cv::imwrite(OUTPUT_DIR + "/" + base + "_output_int8.hdr", out_mat);
            ts.save_write = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            float psnr = 0, ssim = 0;
            string hdr_file = TEST_HDR_DIR + "/" + base + ".hdr";
            
            t = chrono::high_resolution_clock::now();
            cv::Mat hdr_mat = cv::imread(hdr_file, cv::IMREAD_ANYDEPTH | cv::IMREAD_COLOR);
            ts.hdr_gt_open = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
            
            if (!hdr_mat.empty()) {
                ts.hdr_gt_read_decode = ts.hdr_gt_open;
                
                t = chrono::high_resolution_clock::now();
                cv::cvtColor(hdr_mat, hdr_mat, COLOR_BGR2RGB);
                ts.hdr_gt_cvt_color = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                if (hdr_mat.rows != INPUT_HEIGHT || hdr_mat.cols != INPUT_WIDTH) {
                    cv::resize(hdr_mat, hdr_mat, cv::Size(INPUT_WIDTH, INPUT_HEIGHT));
                }
                ts.hdr_gt_resize = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                vector<float> hdr_gt(INPUT_HEIGHT * INPUT_WIDTH * 3);
                ts.hdr_gt_mem_alloc = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                memcpy(hdr_gt.data(), hdr_mat.data, hdr_gt.size() * sizeof(float));
                ts.hdr_gt_copy = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                float hdr_min = *min_element(hdr_gt.begin(), hdr_gt.end());
                float hdr_max = *max_element(hdr_gt.begin(), hdr_gt.end());
                ts.hdr_gt_find_minmax = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                t = chrono::high_resolution_clock::now();
                if (hdr_max > hdr_min) {
                    for (float& val : hdr_gt) val = (val - hdr_min) / (hdr_max - hdr_min);
                }
                ts.hdr_gt_normalize = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - t).count();
                
                int min_sz = min(hdr_gt.size(), out_float.size());
                
                psnr = calculate_psnr(out_float, hdr_gt, min_sz, ts);
                ssim = calculate_ssim(out_float, hdr_gt, min_sz, ts);
                
                total_psnr += psnr;
                total_ssim += ssim;
                total_ts.ldr_open += ts.ldr_open;
                total_ts.ldr_read_decode += ts.ldr_read_decode;
                total_ts.ldr_resize += ts.ldr_resize;
                total_ts.ldr_cvt_color += ts.ldr_cvt_color;
                total_ts.ldr_normalize += ts.ldr_normalize;
                total_ts.ldr_gamma += ts.ldr_gamma;
                total_ts.ldr_mem_alloc += ts.ldr_mem_alloc;
                total_ts.ldr_quant += ts.ldr_quant;
                total_ts.event_open += ts.event_open;
                total_ts.event_parse_magic += ts.event_parse_magic;
                total_ts.event_parse_header += ts.event_parse_header;
                total_ts.event_calc_size += ts.event_calc_size;
                total_ts.event_mem_alloc += ts.event_mem_alloc;
                total_ts.event_read_data += ts.event_read_data;
                total_ts.event_close += ts.event_close;
                total_ts.event_format_detect += ts.event_format_detect;
                total_ts.event_format_convert += ts.event_format_convert;
                total_ts.event_find_minmax += ts.event_find_minmax;
                total_ts.event_normalize += ts.event_normalize;
                total_ts.event_quant += ts.event_quant;
                total_ts.input_mem_alloc += ts.input_mem_alloc;
                total_ts.input_copy_ldr += ts.input_copy_ldr;
                total_ts.input_copy_event += ts.input_copy_event;
                total_ts.npu_set_input_0 += ts.npu_set_input_0;
                total_ts.npu_set_input_1 += ts.npu_set_input_1;
                total_ts.npu_infer += ts.npu_infer;
                total_ts.output_get_data += ts.output_get_data;
                total_ts.output_mem_alloc += ts.output_mem_alloc;
                total_ts.output_dequant += ts.output_dequant;
                total_ts.hdr_gt_open += ts.hdr_gt_open;
                total_ts.hdr_gt_read_decode += ts.hdr_gt_read_decode;
                total_ts.hdr_gt_cvt_color += ts.hdr_gt_cvt_color;
                total_ts.hdr_gt_resize += ts.hdr_gt_resize;
                total_ts.hdr_gt_mem_alloc += ts.hdr_gt_mem_alloc;
                total_ts.hdr_gt_copy += ts.hdr_gt_copy;
                total_ts.hdr_gt_find_minmax += ts.hdr_gt_find_minmax;
                total_ts.hdr_gt_normalize += ts.hdr_gt_normalize;
                total_ts.save_mem_alloc += ts.save_mem_alloc;
                total_ts.save_cvt_color += ts.save_cvt_color;
                total_ts.save_write += ts.save_write;
                total_ts.calc_psnr_find_max += ts.calc_psnr_find_max;
                total_ts.calc_psnr_compute += ts.calc_psnr_compute;
                total_ts.calc_ssim_prepare += ts.calc_ssim_prepare;
                total_ts.calc_ssim_gaussian += ts.calc_ssim_gaussian;
                total_ts.calc_ssim_filter += ts.calc_ssim_filter;
                total_ts.calc_ssim_compute += ts.calc_ssim_compute;
                processed_count++;
                
                cout << "  PSNR: " << fixed << setprecision(2) << psnr << " dB" << endl;
                cout << "  SSIM: " << fixed << setprecision(4) << ssim << endl;
            }
            
            ts.e2e = chrono::duration<double, milli>(chrono::high_resolution_clock::now() - e2e_start).count();
            total_ts.e2e += ts.e2e;
            
            print_time_stats(ts);
        }
        
        cout << "\n\n==============================================" << endl;
        cout << "测试结果汇总 (详细时间分析)" << endl;
        cout << "==============================================" << endl;
        cout << "处理图片: " << processed_count << endl;
        
        if (processed_count > 0) {
            cout << "\n[精度指标]:" << endl;
            cout << "  平均PSNR: " << fixed << setprecision(2) << total_psnr / processed_count << " dB" << endl;
            cout << "  平均SSIM: " << fixed << setprecision(4) << total_ssim / processed_count << endl;
            
            cout << "\n[系统初始化时间]:" << endl;
            cout << "  模型加载:         " << fixed << setprecision(3) << total_ts.model_load << " ms" << endl;
            cout << "  模型初始化:       " << fixed << setprecision(3) << total_ts.model_init << " ms" << endl;
            cout << "  目录扫描:         " << fixed << setprecision(3) << total_ts.dir_scan << " ms" << endl;
            cout << "  文件排序:         " << fixed << setprecision(3) << total_ts.dir_sort << " ms" << endl;
            cout << "  创建输出目录:     " << fixed << setprecision(3) << total_ts.dir_create << " ms" << endl;
            cout << "  预热推理:         " << fixed << setprecision(3) << total_ts.warmup << " ms" << endl;
            double init_total = total_ts.model_load + total_ts.model_init + total_ts.dir_scan + 
                               total_ts.dir_sort + total_ts.dir_create + total_ts.warmup;
            cout << "  初始化总耗时:     " << fixed << setprecision(3) << init_total << " ms" << endl;
            
            cout << "\n[平均时间分析]:" << endl;
            
            cout << "\n  === LDR处理 ===" << endl;
            cout << "    文件打开:        " << fixed << setprecision(3) << total_ts.ldr_open / processed_count << " ms" << endl;
            cout << "    解码读取:        " << fixed << setprecision(3) << total_ts.ldr_read_decode / processed_count << " ms" << endl;
            cout << "    尺寸调整:        " << fixed << setprecision(3) << total_ts.ldr_resize / processed_count << " ms" << endl;
            cout << "    色彩转换(BGR2RGB): " << fixed << setprecision(3) << total_ts.ldr_cvt_color / processed_count << " ms" << endl;
            cout << "    归一化(255):     " << fixed << setprecision(3) << total_ts.ldr_normalize / processed_count << " ms" << endl;
            cout << "    Gamma校正(pow):  " << fixed << setprecision(3) << total_ts.ldr_gamma / processed_count << " ms" << endl;
            cout << "    内存分配:        " << fixed << setprecision(3) << total_ts.ldr_mem_alloc / processed_count << " ms" << endl;
            cout << "    量化(int8):      " << fixed << setprecision(3) << total_ts.ldr_quant / processed_count << " ms" << endl;
            double ldr_total_avg = (total_ts.ldr_open + total_ts.ldr_read_decode + total_ts.ldr_resize + total_ts.ldr_cvt_color +
                                   total_ts.ldr_normalize + total_ts.ldr_gamma + total_ts.ldr_mem_alloc + total_ts.ldr_quant) / processed_count;
            
            cout << "\n  === Event处理 ===" << endl;
            cout << "    文件打开:        " << fixed << setprecision(3) << total_ts.event_open / processed_count << " ms" << endl;
            cout << "    解析Magic:       " << fixed << setprecision(3) << total_ts.event_parse_magic / processed_count << " ms" << endl;
            cout << "    解析Header:      " << fixed << setprecision(3) << total_ts.event_parse_header / processed_count << " ms" << endl;
            cout << "    计算数据大小:    " << fixed << setprecision(3) << total_ts.event_calc_size / processed_count << " ms" << endl;
            cout << "    内存分配:        " << fixed << setprecision(3) << total_ts.event_mem_alloc / processed_count << " ms" << endl;
            cout << "    读取数据:        " << fixed << setprecision(3) << total_ts.event_read_data / processed_count << " ms" << endl;
            cout << "    文件关闭:        " << fixed << setprecision(3) << total_ts.event_close / processed_count << " ms" << endl;
            cout << "    格式检测:        " << fixed << setprecision(3) << total_ts.event_format_detect / processed_count << " ms" << endl;
            cout << "    格式转换(CHW->HWC): " << fixed << setprecision(3) << total_ts.event_format_convert / processed_count << " ms" << endl;
            cout << "    查找MinMax:      " << fixed << setprecision(3) << total_ts.event_find_minmax / processed_count << " ms" << endl;
            cout << "    归一化:          " << fixed << setprecision(3) << total_ts.event_normalize / processed_count << " ms" << endl;
            cout << "    量化(int8):      " << fixed << setprecision(3) << total_ts.event_quant / processed_count << " ms" << endl;
            double event_total_avg = (total_ts.event_open + total_ts.event_parse_magic + total_ts.event_parse_header + total_ts.event_calc_size +
                                      total_ts.event_mem_alloc + total_ts.event_read_data + total_ts.event_close + total_ts.event_format_detect +
                                      total_ts.event_format_convert + total_ts.event_find_minmax + total_ts.event_normalize + total_ts.event_quant) / processed_count;
            
            cout << "\n  === 输入准备 ===" << endl;
            cout << "    LDR数据拷贝:     " << fixed << setprecision(3) << total_ts.input_copy_ldr / processed_count << " ms" << endl;
            cout << "    Event数据拷贝:   " << fixed << setprecision(3) << total_ts.input_copy_event / processed_count << " ms" << endl;
            double input_total_avg = (total_ts.input_copy_ldr + total_ts.input_copy_event) / processed_count;
            
            cout << "\n  === NPU推理 ===" << endl;
            cout << "    设置输入0:       " << fixed << setprecision(3) << total_ts.npu_set_input_0 / processed_count << " ms" << endl;
            cout << "    设置输入1:       " << fixed << setprecision(3) << total_ts.npu_set_input_1 / processed_count << " ms" << endl;
            cout << "    推理执行:        " << fixed << setprecision(3) << total_ts.npu_infer / processed_count << " ms" << endl;
            double npu_total_avg = (total_ts.npu_set_input_0 + total_ts.npu_set_input_1 + total_ts.npu_infer) / processed_count;
            
            cout << "\n  === 输出处理 ===" << endl;
            cout << "    获取输出数据:    " << fixed << setprecision(3) << total_ts.output_get_data / processed_count << " ms" << endl;
            cout << "    内存分配:        " << fixed << setprecision(3) << total_ts.output_mem_alloc / processed_count << " ms" << endl;
            cout << "    反量化(fp32):    " << fixed << setprecision(3) << total_ts.output_dequant / processed_count << " ms" << endl;
            double output_total_avg = (total_ts.output_get_data + total_ts.output_mem_alloc + total_ts.output_dequant) / processed_count;
            
            cout << "\n  === GT处理 ===" << endl;
            cout << "    文件打开:        " << fixed << setprecision(3) << total_ts.hdr_gt_open / processed_count << " ms" << endl;
            cout << "    解码读取:        " << fixed << setprecision(3) << total_ts.hdr_gt_read_decode / processed_count << " ms" << endl;
            cout << "    色彩转换(BGR2RGB): " << fixed << setprecision(3) << total_ts.hdr_gt_cvt_color / processed_count << " ms" << endl;
            cout << "    尺寸调整:        " << fixed << setprecision(3) << total_ts.hdr_gt_resize / processed_count << " ms" << endl;
            cout << "    内存分配:        " << fixed << setprecision(3) << total_ts.hdr_gt_mem_alloc / processed_count << " ms" << endl;
            cout << "    数据拷贝:        " << fixed << setprecision(3) << total_ts.hdr_gt_copy / processed_count << " ms" << endl;
            cout << "    查找MinMax:      " << fixed << setprecision(3) << total_ts.hdr_gt_find_minmax / processed_count << " ms" << endl;
            cout << "    归一化:          " << fixed << setprecision(3) << total_ts.hdr_gt_normalize / processed_count << " ms" << endl;
            double gt_total_avg = (total_ts.hdr_gt_open + total_ts.hdr_gt_read_decode + total_ts.hdr_gt_cvt_color + total_ts.hdr_gt_resize +
                                   total_ts.hdr_gt_mem_alloc + total_ts.hdr_gt_copy + total_ts.hdr_gt_find_minmax + total_ts.hdr_gt_normalize) / processed_count;
            
            cout << "\n  === 保存HDR ===" << endl;
            cout << "    内存分配:        " << fixed << setprecision(3) << total_ts.save_mem_alloc / processed_count << " ms" << endl;
            cout << "    色彩转换(RGB2BGR): " << fixed << setprecision(3) << total_ts.save_cvt_color / processed_count << " ms" << endl;
            cout << "    写入文件:        " << fixed << setprecision(3) << total_ts.save_write / processed_count << " ms" << endl;
            double save_total_avg = (total_ts.save_mem_alloc + total_ts.save_cvt_color + total_ts.save_write) / processed_count;
            
            cout << "\n  === 评估计算 ===" << endl;
            cout << "    PSNR-找最大值:   " << fixed << setprecision(3) << total_ts.calc_psnr_find_max / processed_count << " ms" << endl;
            cout << "    PSNR-计算MSE:    " << fixed << setprecision(3) << total_ts.calc_psnr_compute / processed_count << " ms" << endl;
            cout << "    SSIM-准备数据:   " << fixed << setprecision(3) << total_ts.calc_ssim_prepare / processed_count << " ms" << endl;
            cout << "    SSIM-高斯核:     " << fixed << setprecision(3) << total_ts.calc_ssim_gaussian / processed_count << " ms" << endl;
            cout << "    SSIM-滤波:       " << fixed << setprecision(3) << total_ts.calc_ssim_filter / processed_count << " ms" << endl;
            cout << "    SSIM-计算:       " << fixed << setprecision(3) << total_ts.calc_ssim_compute / processed_count << " ms" << endl;
            double calc_total_avg = (total_ts.calc_psnr_find_max + total_ts.calc_psnr_compute + total_ts.calc_ssim_prepare +
                                     total_ts.calc_ssim_gaussian + total_ts.calc_ssim_filter + total_ts.calc_ssim_compute) / processed_count;
            
            double e2e_avg = total_ts.e2e / processed_count;
            
            cout << "\n  === 端到端 ===" << endl;
            cout << "    端到端总延迟:    " << fixed << setprecision(3) << e2e_avg << " ms" << endl;
            
            cout << "\n  [耗时占比分析]:" << endl;
            cout << "    LDR处理:         " << fixed << setprecision(2) << (ldr_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << ldr_total_avg << " ms)" << endl;
            cout << "    Event处理:       " << fixed << setprecision(2) << (event_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << event_total_avg << " ms)" << endl;
            cout << "    输入准备:        " << fixed << setprecision(2) << (input_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << input_total_avg << " ms)" << endl;
            cout << "    NPU推理:         " << fixed << setprecision(2) << (npu_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << npu_total_avg << " ms)" << endl;
            cout << "    输出处理:        " << fixed << setprecision(2) << (output_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << output_total_avg << " ms)" << endl;
            cout << "    GT处理:          " << fixed << setprecision(2) << (gt_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << gt_total_avg << " ms)" << endl;
            cout << "    保存HDR:         " << fixed << setprecision(2) << (save_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << save_total_avg << " ms)" << endl;
            cout << "    评估计算:        " << fixed << setprecision(2) << (calc_total_avg / e2e_avg * 100) << "% (" << fixed << setprecision(3) << calc_total_avg << " ms)" << endl;
        }
        
        cout << "\n输出目录: " << OUTPUT_DIR << endl;
        cout << "\n测试完成！" << endl;
        
    } catch (const exception& e) {
        cerr << "\n错误: " << e.what() << endl;
        return -1;
    }
    
    return 0;
}