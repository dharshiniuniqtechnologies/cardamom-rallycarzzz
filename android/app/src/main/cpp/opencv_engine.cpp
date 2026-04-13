#include <algorithm>
#include <android/log.h>
#include <cmath>
#include <numeric>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>
#include <opencv2/opencv.hpp>
#include <string>
#include <vector>

#define LOG_TAG "CardamomCV"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

extern "C" {

// ──────────────────────────────────────────────────────────────────────────────
// 1. VERSION CHECK
// ──────────────────────────────────────────────────────────────────────────────
__attribute__((visibility("default"))) __attribute__((used)) const char *
getOpenCVVersion() {
  return CV_VERSION;
}

// ──────────────────────────────────────────────────────────────────────────────
// 2. IMAGE QUALITY – Blur Detection via Laplacian Variance
// ──────────────────────────────────────────────────────────────────────────────
__attribute__((visibility("default"))) __attribute__((used)) double
computeBlurScore(const uint8_t *rgba, int width, int height) {
  cv::Mat src(height, width, CV_8UC4, const_cast<uint8_t *>(rgba));
  cv::Mat gray;
  cv::cvtColor(src, gray, cv::COLOR_RGBA2GRAY);
  cv::Mat laplacian;
  cv::Laplacian(gray, laplacian, CV_64F);
  cv::Scalar mean, stddev;
  cv::meanStdDev(laplacian, mean, stddev);
  return stddev[0] * stddev[0];
}

// ──────────────────────────────────────────────────────────────────────────────
// 3. LIGHTING VALIDATION – returns mean luminance (0…255)
// ──────────────────────────────────────────────────────────────────────────────
__attribute__((visibility("default"))) __attribute__((used)) double
computeMeanLuminance(const uint8_t *rgba, int width, int height) {
  cv::Mat src(height, width, CV_8UC4, const_cast<uint8_t *>(rgba));
  cv::Mat gray;
  cv::cvtColor(src, gray, cv::COLOR_RGBA2GRAY);
  return cv::mean(gray)[0];
}

// ──────────────────────────────────────────────────────────────────────────────
// Helper: compute median of a vector
// ──────────────────────────────────────────────────────────────────────────────
static double computeMedian(std::vector<double> v) {
  if (v.empty()) return 0.0;
  size_t n = v.size();
  std::sort(v.begin(), v.end());
  if (n % 2 == 0)
    return (v[n / 2 - 1] + v[n / 2]) / 2.0;
  return v[n / 2];
}

// Helper: check if contour center overlaps any detected coin
static bool isNearCoin(const cv::Moments &m,
                       const std::vector<cv::Vec3f> &coins, float margin) {
  if (m.m00 == 0) return false;
  float cx = (float)(m.m10 / m.m00);
  float cy = (float)(m.m01 / m.m00);
  for (auto &c : coins) {
    float dx = cx - c[0], dy = cy - c[1];
    float dist = std::sqrt(dx * dx + dy * dy);
    if (dist < c[2] * margin) return true;
  }
  return false;
}

// ──────────────────────────────────────────────────────────────────────────────
// 4. MAIN MEASUREMENT PIPELINE
// ──────────────────────────────────────────────────────────────────────────────
__attribute__((visibility("default"))) __attribute__((used)) const char *
measureCardamoms(const uint8_t *rgba, int width, int height,
                 double coinDiameterMm, const char *outPath) {
  static std::string result;

  try {
    cv::Mat src(height, width, CV_8UC4, const_cast<uint8_t *>(rgba));
    cv::Mat bgr;
    cv::cvtColor(src, bgr, cv::COLOR_RGBA2BGR);
    cv::Mat canvas = bgr.clone();

    LOGI("Pipeline start: %dx%d coinDiameterMm=%.1f", width, height, coinDiameterMm);

    // FIX 8: Adaptive morphology kernel size based on image resolution
    int kSize = std::max(3, width / 120);
    if (kSize % 2 == 0) kSize++;  // must be odd
    LOGI("Adaptive kernel size: %d (from width=%d)", kSize, width);

    // ── 4a. CLAHE to normalise exposure ──────────────────────────────────
    cv::Mat lab;
    cv::cvtColor(bgr, lab, cv::COLOR_BGR2Lab);
    std::vector<cv::Mat> labChannels(3);
    cv::split(lab, labChannels);
    cv::Ptr<cv::CLAHE> clahe = cv::createCLAHE(2.0, cv::Size(8, 8));
    clahe->apply(labChannels[0], labChannels[0]);
    cv::merge(labChannels, lab);
    cv::Mat enhanced;
    cv::cvtColor(lab, enhanced, cv::COLOR_Lab2BGR);

    cv::Mat grayEnhanced;
    cv::cvtColor(enhanced, grayEnhanced, cv::COLOR_BGR2GRAY);

    cv::Mat grayOrig;
    cv::cvtColor(bgr, grayOrig, cv::COLOR_BGR2GRAY);

    // Prepare HSV for color-based checks
    cv::Mat hsv;
    cv::cvtColor(bgr, hsv, cv::COLOR_BGR2HSV);

    // ── 4b. COIN DETECTION (FIX 1 + FIX 2) ──────────────────────────────
    cv::Mat blurredForCoins;
    cv::GaussianBlur(grayOrig, blurredForCoins, cv::Size(9, 9), 2);

    std::vector<cv::Vec3f> rawCircles;
    int minDim = std::min(width, height);

    // FIX 1: Strict minimum radius — coin must be at least 5% of image
    int minR = (int)(minDim * 0.05);
    int maxR = (int)(minDim * 0.20);
    LOGI("Coin search: minR=%d maxR=%d", minR, maxR);

    // Sweep parameters to find circles
    double dpValues[] = {1.0, 1.2, 1.5};
    int cannyValues[] = {100, 80, 60};
    int p2Values[] = {40, 35, 30, 25, 20};

    for (int di = 0; di < 3 && rawCircles.empty(); di++) {
      for (int ci = 0; ci < 3 && rawCircles.empty(); ci++) {
        for (int pi = 0; pi < 5 && rawCircles.empty(); pi++) {
          cv::HoughCircles(blurredForCoins, rawCircles, cv::HOUGH_GRADIENT,
                           dpValues[di], (double)minDim / 8, cannyValues[ci],
                           p2Values[pi], minR, maxR);
        }
      }
    }

    LOGI("HoughCircles found %d candidates", (int)rawCircles.size());

    double scaleMmPerPx = 0.0;
    double coinRadiusPx = 0.0;
    cv::Vec3f validatedCoin(0, 0, 0);
    bool coinFound = false;

    // Validate each candidate with strict filters
    cv::Mat edgesForCoin;
    cv::Canny(blurredForCoins, edgesForCoin, 50, 150);

    for (auto &c : rawCircles) {
      float cx = c[0], cy = c[1], cr = c[2];

      // FIX 1: Ignore small circles
      if (cr < minDim * 0.05) {
        LOGI("  Coin candidate (%.0f,%.0f) r=%.1f REJECTED: too small", cx, cy, cr);
        continue;
      }

      // Ensure fully within image with margin
      if (cx - cr < 5 || cy - cr < 5 || cx + cr >= width - 5 || cy + cr >= height - 5) {
        LOGI("  Coin candidate (%.0f,%.0f) r=%.1f REJECTED: out of bounds", cx, cy, cr);
        continue;
      }

      // FIX 1: Strict circularity via boundary edge sampling
      int edgeHits = 0;
      int totalSamples = 36;
      for (int s = 0; s < totalSamples; s++) {
        double angle = 2.0 * CV_PI * s / totalSamples;
        int px = (int)(cx + cr * cos(angle));
        int py = (int)(cy + cr * sin(angle));
        // Check 3x3 neighborhood for edge
        for (int dy = -2; dy <= 2 && px >= 2 && px < width - 2 && py >= 2 && py < height - 2; dy++) {
          for (int dx = -2; dx <= 2; dx++) {
            if (edgesForCoin.at<uchar>(py + dy, px + dx) > 0) {
              edgeHits++;
              goto coinNextSample;
            }
          }
        }
        coinNextSample:;
      }

      double circularity = (double)edgeHits / totalSamples;
      LOGI("  Coin candidate (%.0f,%.0f) r=%.1f circularity=%.2f", cx, cy, cr, circularity);

      // FIX 1: STRICT circularity filter
      if (circularity < 0.7) {
        LOGI("    REJECTED: circularity %.2f < 0.7", circularity);
        continue;
      }

      // FIX 2: Coin COLOR validation — coins are metallic, low saturation
      cv::Mat maskCircle = cv::Mat::zeros(height, width, CV_8UC1);
      cv::circle(maskCircle, cv::Point((int)cx, (int)cy), (int)(cr * 0.8),
                 cv::Scalar(255), -1);
      cv::Scalar meanHSV = cv::mean(hsv, maskCircle);
      LOGI("    Coin HSV: H=%.1f S=%.1f V=%.1f", meanHSV[0], meanHSV[1], meanHSV[2]);

      if (meanHSV[1] > 60) {
        LOGI("    REJECTED: saturation %.1f > 60 (too colorful, likely a pod)", meanHSV[1]);
        continue;
      }

      // This candidate passed all checks — pick largest radius
      if (cr > validatedCoin[2]) {
        validatedCoin = c;
        coinFound = true;
      }
    }

    std::vector<cv::Vec3f> coins;

    if (coinFound) {
      coins.push_back(validatedCoin);
      coinRadiusPx = validatedCoin[2];
      double coinDiameterPx = coinRadiusPx * 2.0;
      scaleMmPerPx = coinDiameterMm / coinDiameterPx;

      // Draw coin
      cv::circle(canvas, cv::Point((int)validatedCoin[0], (int)validatedCoin[1]),
                 (int)coinRadiusPx, cv::Scalar(0, 255, 0), 3);
      char coinLabel[80];
      snprintf(coinLabel, sizeof(coinLabel), "Coin: %.1fmm (d=%.0fpx)",
               coinDiameterMm, coinDiameterPx);
      cv::putText(canvas, coinLabel,
                  cv::Point((int)validatedCoin[0] - 80,
                            (int)validatedCoin[1] - (int)coinRadiusPx - 15),
                  cv::FONT_HERSHEY_SIMPLEX, 0.6, cv::Scalar(0, 255, 0), 2);

      LOGI("COIN VALIDATED: (%.0f,%.0f) r=%.1fpx d=%.1fpx scale=%.5f mm/px",
           validatedCoin[0], validatedCoin[1], coinRadiusPx,
           coinDiameterPx, scaleMmPerPx);
    } else {
      LOGE("No coin detected — using fallback scale");
      scaleMmPerPx = 100.0 / (double)width;
      coinRadiusPx = -1;
    }

    // ── 4c. CARDAMOM SEGMENTATION (FIX 3 + FIX 8) ───────────────────────

    cv::Mat grayBlur;
    cv::GaussianBlur(grayEnhanced, grayBlur, cv::Size(9, 9), 2);

    // --- Step 1: Adaptive threshold on CLAHE-enhanced image ---
    int blockSize = 151;
    if (blockSize % 2 == 0) blockSize++;
    cv::Mat adaptMask;
    cv::adaptiveThreshold(grayBlur, adaptMask, 255,
                          cv::ADAPTIVE_THRESH_GAUSSIAN_C,
                          cv::THRESH_BINARY_INV, blockSize, 8);

    // --- Step 2: Color-based mask (FIX 3) ---
    // Cardamom pods are greenish-brown. Detect them by color range in HSV.
    // Green cardamoms: H=25-85, S>15, V=40-220
    // Dried/pale:      H=15-45, S>8,  V=60-240
    // Use a wide range to capture both
    cv::Mat colorMask;
    cv::inRange(hsv, cv::Scalar(10, 8, 30), cv::Scalar(90, 255, 240), colorMask);

    // --- Step 3: Edge-refined mask (FIX 3) ---
    cv::Mat edges;
    cv::Canny(grayEnhanced, edges, 40, 120);

    // Dilate edges to make them thicker for intersection
    cv::Mat edgeDilated;
    cv::Mat kernelEdge = cv::getStructuringElement(cv::MORPH_ELLIPSE, cv::Size(5, 5));
    cv::dilate(edges, edgeDilated, kernelEdge, cv::Point(-1, -1), 2);

    // --- Step 4: Combine all masks ---
    // Primary: adaptive threshold AND color → finds dark, colored regions
    cv::Mat primaryMask;
    cv::bitwise_and(adaptMask, colorMask, primaryMask);

    // Edge-enhanced: color regions that have edges → real objects, not flat areas
    cv::Mat edgeMask;
    cv::bitwise_and(colorMask, edgeDilated, edgeMask);

    // Union: either primary detection or edge-confirmed color
    cv::Mat combined;
    cv::bitwise_or(primaryMask, edgeMask, combined);

    // Otsu as supplementary: catches high-contrast pods adaptive may miss
    cv::Mat otsuMask;
    cv::threshold(grayBlur, otsuMask, 0, 255,
                  cv::THRESH_BINARY_INV | cv::THRESH_OTSU);
    cv::Mat otsuFiltered;
    cv::bitwise_and(otsuMask, colorMask, otsuFiltered);
    cv::bitwise_or(combined, otsuFiltered, combined);

    // Mask out coin region
    for (auto &c : coins) {
      cv::circle(combined, cv::Point((int)c[0], (int)c[1]),
                 (int)(c[2] * 1.2), cv::Scalar(0), -1);
    }

    // --- Step 5: Morphological cleanup (FIX 8: adaptive kernel) ---
    // Close: fill internal holes
    cv::Mat kernelClose = cv::getStructuringElement(
        cv::MORPH_ELLIPSE, cv::Size(kSize + 2, kSize + 2));
    cv::morphologyEx(combined, combined, cv::MORPH_CLOSE, kernelClose,
                     cv::Point(-1, -1), 2);

    // Open: remove thin noise
    cv::Mat kernelOpen = cv::getStructuringElement(
        cv::MORPH_ELLIPSE, cv::Size(kSize, kSize));
    cv::morphologyEx(combined, combined, cv::MORPH_OPEN, kernelOpen,
                     cv::Point(-1, -1), 1);

    int fgPixels = cv::countNonZero(combined);
    LOGI("Foreground: %.4f (%d px)", (double)fgPixels / (width * height), fgPixels);

    // ── 4d. FIND CONTOURS & MEASURE (FIX 4 + FIX 7) ─────────────────────
    std::vector<std::vector<cv::Point>> allContours;
    cv::findContours(combined.clone(), allContours, cv::RETR_EXTERNAL,
                     cv::CHAIN_APPROX_SIMPLE);
    LOGI("Raw contours: %d", (int)allContours.size());

    double pixelAreaMm2 = scaleMmPerPx * scaleMmPerPx;
    double minCardAreaPx = 5.0 / pixelAreaMm2;
    double maxCardAreaPx = 350.0 / pixelAreaMm2;
    LOGI("Area filter: min=%.0f max=%.0f px", minCardAreaPx, maxCardAreaPx);

    std::vector<double> feretDiameters;
    std::vector<double> widthsMm;
    std::vector<double> heightsMm;
    int podIndex = 0;

    for (auto &cnt : allContours) {
      if (cnt.size() < 5) continue;

      double area = cv::contourArea(cnt);
      if (area < minCardAreaPx || area > maxCardAreaPx) continue;

      // Skip if overlapping with coin
      cv::Moments mom = cv::moments(cnt);
      if (isNearCoin(mom, coins, 1.3)) continue;

      // FIX 4: Solidity filter — reject irregular/noisy shapes
      std::vector<cv::Point> hull;
      cv::convexHull(cnt, hull);
      double hullArea = cv::contourArea(hull);
      double solidity = (hullArea > 0) ? area / hullArea : 0;

      if (solidity < 0.65) {
        LOGI("  Contour area=%.0f solidity=%.2f REJECTED (irregular)", area, solidity);
        continue;
      }

      // Fit ellipse for precise measurement
      cv::RotatedRect ell = cv::fitEllipse(cnt);
      double ellMinorPx = std::min(ell.size.width, ell.size.height);
      double ellMajorPx = std::max(ell.size.width, ell.size.height);
      double aspectRatio = ellMajorPx / std::max(ellMinorPx, 1.0);

      // Aspect ratio: cardamom pods are 1.2 to 5.0
      if (aspectRatio > 5.0 || aspectRatio < 1.2) {
        LOGI("  Contour area=%.0f aspect=%.1f REJECTED", area, aspectRatio);
        continue;
      }

      // FIX 7: Confidence score = solidity × (1/aspect_deviation) × area_ratio
      // Higher → more likely a real pod
      double idealAspect = 2.2; // typical cardamom
      double aspectDev = std::abs(aspectRatio - idealAspect) / idealAspect;
      double areaRatio = area / (ellMinorPx * ellMajorPx * CV_PI / 4.0);
      double confidence = solidity * (1.0 / (1.0 + aspectDev)) * std::min(areaRatio, 1.0);

      if (confidence < 0.40) {
        LOGI("  Contour area=%.0f confidence=%.2f REJECTED (low confidence)", area, confidence);
        continue;
      }

      // Convert to mm
      double wMm = ellMinorPx * scaleMmPerPx;
      double hMm = ellMajorPx * scaleMmPerPx;
      double feretMm = hMm;

      // Sanity: cardamom width 2-12mm, length 4-28mm
      if (hMm < 3.0 || hMm > 28.0 || wMm < 1.5 || wMm > 12.0) {
        LOGI("  Contour W=%.1f L=%.1f mm OUT OF RANGE", wMm, hMm);
        continue;
      }

      feretDiameters.push_back(feretMm);
      widthsMm.push_back(wMm);
      heightsMm.push_back(hMm);
      podIndex++;

      // ── Draw annotations ──
      // Green ellipse boundary
      cv::ellipse(canvas, ell, cv::Scalar(0, 255, 0), 2);

      // Draw precise axis lines through ellipse center
      double angleRad = ell.angle * CV_PI / 180.0;
      cv::Point2f center = ell.center;

      // Major axis = length (cyan line)
      double hMaj = ellMajorPx / 2.0;
      cv::Point2f maj1(center.x + hMaj * sin(angleRad),
                       center.y - hMaj * cos(angleRad));
      cv::Point2f maj2(center.x - hMaj * sin(angleRad),
                       center.y + hMaj * cos(angleRad));
      cv::line(canvas, maj1, maj2, cv::Scalar(255, 255, 0), 1);

      // Minor axis = width (yellow line)
      double hMin = ellMinorPx / 2.0;
      cv::Point2f min1(center.x + hMin * cos(angleRad),
                       center.y + hMin * sin(angleRad));
      cv::Point2f min2(center.x - hMin * cos(angleRad),
                       center.y - hMin * sin(angleRad));
      cv::line(canvas, min1, min2, cv::Scalar(0, 255, 255), 1);

      // Grade
      char grade = 'D';
      if (wMm >= 7.5) grade = 'A';
      else if (wMm >= 6.5) grade = 'B';
      else if (wMm >= 5.5) grade = 'C';

      // Label with confidence
      char labelTxt[96];
      snprintf(labelTxt, sizeof(labelTxt), "[%c] W:%.1f L:%.1f (%.0f%%)",
               grade, wMm, hMm, confidence * 100);

      int labelY = (int)(center.y + ellMajorPx * 0.5) + 18;
      int labelX = std::max(5, (int)(center.x) - 70);
      if (labelY > height - 10) labelY = height - 10;

      cv::putText(canvas, labelTxt, cv::Point(labelX, labelY),
                  cv::FONT_HERSHEY_SIMPLEX, 0.42, cv::Scalar(0, 0, 255), 2);

      LOGI("  Pod #%d: ell(%.1fx%.1fpx) W=%.1fmm L=%.1fmm aspect=%.2f "
           "solidity=%.2f confidence=%.2f grade=%c",
           podIndex, ellMinorPx, ellMajorPx, wMm, hMm,
           aspectRatio, solidity, confidence, grade);
    }

    // ── 4e. BUILD RESULT STRING ──────────────────────────────────────────
    if (feretDiameters.empty()) {
      LOGE("No pods detected");
      if (outPath != nullptr && outPath[0] != '\0') {
        cv::Mat maskBgr;
        cv::cvtColor(combined, maskBgr, cv::COLOR_GRAY2BGR);
        cv::Mat debugImg = canvas.clone();
        maskBgr.setTo(cv::Scalar(0, 0, 255), combined > 0);
        cv::addWeighted(debugImg, 0.5, maskBgr, 0.5, 0, debugImg);
        cv::putText(debugImg, "DEBUG: No pods. Showing Mask.",
                    cv::Point(40, height / 2), cv::FONT_HERSHEY_SIMPLEX, 1.0,
                    cv::Scalar(0, 0, 255), 3);
        cv::imwrite(outPath, debugImg);
      }
      char buf[512];
      snprintf(buf, sizeof(buf),
               "coin_radius_px=%.2f;scale_mm_per_px=%.5f;count=0;"
               "mean=0.0;max=0.0;min=0.0;",
               coinRadiusPx, scaleMmPerPx);
      result = std::string(buf) + "diameters=;widths=;heights=";
      return result.c_str();
    }

    // Save annotated image
    if (outPath != nullptr && outPath[0] != '\0') {
      // FIX 6: Use median instead of mean for summary
      double medianW = computeMedian(widthsMm);
      double medianL = computeMedian(heightsMm);

      char summaryTxt[160];
      snprintf(summaryTxt, sizeof(summaryTxt),
               "%d pods | Scale: %.4f mm/px | Med W:%.1f L:%.1f",
               (int)feretDiameters.size(), scaleMmPerPx, medianW, medianL);
      cv::rectangle(canvas, cv::Point(0, 0), cv::Point(width, 40),
                    cv::Scalar(0, 0, 0), -1);
      cv::putText(canvas, summaryTxt, cv::Point(10, 28),
                  cv::FONT_HERSHEY_SIMPLEX, 0.65, cv::Scalar(0, 255, 255), 2);

      cv::imwrite(outPath, canvas);
    }

    // FIX 6: Compute median as primary stat (robust to outliers)
    double medianDiam = computeMedian(feretDiameters);
    double sum = 0, maxD = feretDiameters[0], minD = feretDiameters[0];
    for (double d : feretDiameters) {
      sum += d;
      if (d > maxD) maxD = d;
      if (d < minD) minD = d;
    }
    double mean = sum / feretDiameters.size();

    auto joinDoubles = [](const std::vector<double> &v) -> std::string {
      std::string s;
      for (size_t i = 0; i < v.size(); i++) {
        if (i) s += ",";
        char buf[32];
        snprintf(buf, sizeof(buf), "%.2f", v[i]);
        s += buf;
      }
      return s;
    };

    char buf[512];
    snprintf(buf, sizeof(buf),
             "coin_radius_px=%.2f;scale_mm_per_px=%.5f;count=%d;"
             "mean=%.2f;max=%.2f;min=%.2f;median=%.2f;",
             coinRadiusPx, scaleMmPerPx, (int)feretDiameters.size(),
             mean, maxD, minD, medianDiam);

    result = std::string(buf) + "diameters=" + joinDoubles(feretDiameters) +
             ";" + "widths=" + joinDoubles(widthsMm) + ";" +
             "heights=" + joinDoubles(heightsMm);

    LOGI("Done: %d pods. mean=%.2f median=%.2f max=%.2f min=%.2f",
         (int)feretDiameters.size(), mean, medianDiam, maxD, minD);
    return result.c_str();

  } catch (const cv::Exception &e) {
    LOGE("OpenCV Exception: %s", e.what());
    result = std::string("error=") + e.what();
    return result.c_str();
  } catch (const std::exception &e) {
    LOGE("Exception: %s", e.what());
    result = std::string("error=") + e.what();
    return result.c_str();
  }
}

// ──────────────────────────────────────────────────────────────────────────────
// 5. YOLO-BASED MEASUREMENT PIPELINE
// ──────────────────────────────────────────────────────────────────────────────
__attribute__((visibility("default"))) __attribute__((used)) const char *
measureFromDetections(const uint8_t *rgba, int width, int height,
                      const uint8_t *labelMask, const int32_t *classIds,
                      int numDetections, double coinDiameterMm,
                      const char *outPath) {
  static std::string result;
  try {
    cv::Mat src(height, width, CV_8UC4, const_cast<uint8_t *>(rgba));
    cv::Mat bgr;
    cv::cvtColor(src, bgr, cv::COLOR_RGBA2BGR);
    cv::Mat canvas = bgr.clone();
    cv::Mat labels(height, width, CV_8UC1, const_cast<uint8_t *>(labelMask));

    LOGI("YOLO Pipeline start: %dx%d, numDetections=%d", width, height, numDetections);

    double scaleMmPerPx = 0.0;
    double coinRadiusPx = 0.0;

    // First pass: find the coin to establish scale
    for (int i = 1; i <= numDetections; i++) {
      if (classIds[i] == 1) { // 1 = Coin
        cv::Mat singleMask = (labels == i);
        std::vector<std::vector<cv::Point>> contours;
        cv::findContours(singleMask, contours, cv::RETR_EXTERNAL, cv::CHAIN_APPROX_SIMPLE);
        if (!contours.empty()) {
          // get largest contour
          auto largest = std::max_element(contours.begin(), contours.end(),
            [](const std::vector<cv::Point>& a, const std::vector<cv::Point>& b){
              return cv::contourArea(a) < cv::contourArea(b);
            });
            
          cv::Point2f center;
          float radius;
          cv::minEnclosingCircle(*largest, center, radius);
          coinRadiusPx = radius;
          scaleMmPerPx = coinDiameterMm / (radius * 2.0);

          cv::circle(canvas, center, (int)radius, cv::Scalar(0, 255, 0), 3);
          char lbl[64];
          snprintf(lbl, sizeof(lbl), "Coin %.1fmm", coinDiameterMm);
          cv::putText(canvas, lbl, cv::Point(center.x - 40, center.y - radius - 10),
                      cv::FONT_HERSHEY_SIMPLEX, 0.6, cv::Scalar(0, 255, 0), 2);
          LOGI("Found Coin mask %d: r=%.1f px, scale=%.5f", i, radius, scaleMmPerPx);
        }
      }
    }

    if (scaleMmPerPx == 0.0) {
      LOGE("No coin found in YOLO detections. Using fallback scale.");
      scaleMmPerPx = 100.0 / width;
    }

    std::vector<double> lengthsMm;  // principal axis extent
    std::vector<double> widthsMm;   // inscribed circle diameter

    // ─────────────────────────────────────────────────────────────────────────
    // Second pass: measure cardamom pods
    //   WIDTH  → Distance Transform inscribed circle (2 × maxDist)
    //   LENGTH → Principal axis from image moments (contour projection)
    // ─────────────────────────────────────────────────────────────────────────
    for (int i = 1; i <= numDetections; i++) {
      if (classIds[i] != 0) continue; // 0 = Cardamom

      cv::Mat singleMask = (labels == i);

      // ── Step 1: Morphological cleaning ───────────────────────────────────────
      cv::Mat cleanMask;
      cv::morphologyEx(singleMask, cleanMask, cv::MORPH_CLOSE,
                       cv::getStructuringElement(cv::MORPH_ELLIPSE, cv::Size(5,5)));
      cv::morphologyEx(cleanMask, cleanMask, cv::MORPH_OPEN,
                       cv::getStructuringElement(cv::MORPH_ELLIPSE, cv::Size(3,3)));

      // ── Step 2: Largest contour ───────────────────────────────────────────────
      std::vector<std::vector<cv::Point>> contours;
      cv::findContours(cleanMask, contours, cv::RETR_EXTERNAL, cv::CHAIN_APPROX_SIMPLE);
      if (contours.empty()) continue;
      auto it = std::max_element(contours.begin(), contours.end(),
          [](const std::vector<cv::Point>& a, const std::vector<cv::Point>& b){
            return cv::contourArea(a) < cv::contourArea(b);
          });
      if (it->size() < 3 || cv::contourArea(*it) < 50) continue;

      // ── Step 3: Filled contour mask → Distance Transform → WIDTH ─────────────
      cv::Mat filledMask = cv::Mat::zeros(cleanMask.size(), CV_8UC1);
      cv::drawContours(filledMask, contours, (int)(it - contours.begin()),
                       cv::Scalar(255), cv::FILLED);

      cv::Mat dist;
      cv::distanceTransform(filledMask, dist, cv::DIST_L2, 5);

      double maxDist;
      cv::Point maxLoc;
      cv::minMaxLoc(dist, nullptr, &maxDist, nullptr, &maxLoc);

      double widthMm = 2.0 * maxDist * scaleMmPerPx;  // true inscribed diameter

      // ── Step 4: Image Moments → Principal Axis → LENGTH ──────────────────────
      cv::Moments mom = cv::moments(filledMask);
      // Orientation angle of the major axis (in radians)
      double theta = 0.5 * std::atan2(2.0 * mom.mu11,
                                      mom.mu20 - mom.mu02);
      // Unit vector along principal (long) axis
      double cosT = std::cos(theta);
      double sinT = std::sin(theta);

      // Project every contour point onto the principal axis → find extent
      double projMin = 1e9, projMax = -1e9;
      cv::Point2f projMinPt, projMaxPt;
      for (const auto& pt : *it) {
        double proj = pt.x * cosT + pt.y * sinT;
        if (proj < projMin) { projMin = proj; projMinPt = pt; }
        if (proj > projMax) { projMax = proj; projMaxPt = pt; }
      }
      double lengthPx = projMax - projMin;
      double lengthMm = lengthPx * scaleMmPerPx;

      // Ensure width <= length
      if (widthMm > lengthMm) std::swap(widthMm, lengthMm);

      lengthsMm.push_back(lengthMm);
      widthsMm.push_back(widthMm);

      LOGI("Pod %d: inscribed_r=%.1fpx → W=%.2fmm | axis_len=%.1fpx → L=%.2fmm",
           i, maxDist, widthMm, lengthPx, lengthMm);

      // ── Step 5: Grading based on inscribed-circle width ──────────────────────
      char grade = 'D';
      if (widthMm >= 8.0) grade = 'A';
      else if (widthMm >= 7.0) grade = 'B';
      else if (widthMm >= 6.0) grade = 'C';

      // ── Step 6: Annotate canvas ───────────────────────────────────────────────

      // Draw magenta inscribed circle
      cv::circle(canvas, maxLoc, (int)maxDist, cv::Scalar(255, 0, 255), 2);
      cv::circle(canvas, maxLoc, 3,            cv::Scalar(255, 0, 255), -1);

      // Draw width diameter line — perpendicular to principal axis, through inscribed center
      cv::Point2f perpDir(-(float)sinT, (float)cosT);
      cv::Point2f wP1 = cv::Point2f(maxLoc) - perpDir * (float)maxDist;
      cv::Point2f wP2 = cv::Point2f(maxLoc) + perpDir * (float)maxDist;
      cv::line(canvas, wP1, wP2, cv::Scalar(255, 0, 255), 2);

      // Draw small red text with Grade and Width
      char labelTxt[64];
      snprintf(labelTxt, sizeof(labelTxt), "[%c] W:%.1f", grade, widthMm);
      cv::Point2f centroid((float)(mom.m10 / mom.m00), (float)(mom.m01 / mom.m00));
      
      // Center the text roughly on the pod
      int bl = 0;
      cv::Size ts = cv::getTextSize(labelTxt, cv::FONT_HERSHEY_SIMPLEX, 0.4, 1, &bl);
      cv::Point labelPos((int)centroid.x - ts.width / 2, (int)centroid.y + ts.height / 2);
      
      // Small dark translucent background for readability
      cv::rectangle(canvas,
                    cv::Point(labelPos.x - 2, labelPos.y - ts.height - 2),
                    cv::Point(labelPos.x + ts.width + 2, labelPos.y + bl + 2),
                    cv::Scalar(0, 0, 0), -1);
                    
      // Red text as requested
      cv::putText(canvas, labelTxt, labelPos,
                  cv::FONT_HERSHEY_SIMPLEX, 0.4, cv::Scalar(0, 0, 255), 1);
    }


    if (outPath != nullptr && outPath[0] != '\0') {
      double medianW = computeMedian(widthsMm);
      char summaryTxt[160];
      snprintf(summaryTxt, sizeof(summaryTxt),
               "YOLO: %d pods | Med W:%.1f mm",
               (int)widthsMm.size(), medianW);
      cv::rectangle(canvas, cv::Point(0, 0), cv::Point(width, 42), cv::Scalar(0,0,0), -1);
      cv::putText(canvas, summaryTxt, cv::Point(8, 28),
                  cv::FONT_HERSHEY_SIMPLEX, 0.55, cv::Scalar(0, 255, 255), 2);
      cv::imwrite(outPath, canvas);
    }

    // Statistics on width (inscribed circle diameter)
    double medianW = computeMedian(widthsMm);
    double medianL = computeMedian(lengthsMm);
    double sumW = 0, maxW = widthsMm.empty() ? 0 : widthsMm[0],
                      minW = widthsMm.empty() ? 0 : widthsMm[0];
    for (double d : widthsMm) {
      sumW += d;
      if (d > maxW) maxW = d;
      if (d < minW) minW = d;
    }
    double meanW = widthsMm.empty() ? 0 : sumW / widthsMm.size();

    auto joinDoubles = [](const std::vector<double> &v) -> std::string {
      std::string s;
      for (size_t k = 0; k < v.size(); k++) {
        if (k) s += ",";
        char b[32];
        snprintf(b, sizeof(b), "%.2f", v[k]);
        s += b;
      }
      return s;
    };

    char buf[512];
    snprintf(buf, sizeof(buf),
             "coin_radius_px=%.2f;scale_mm_per_px=%.5f;count=%d;"
             "mean=%.2f;max=%.2f;min=%.2f;median=%.2f;median_length=%.2f;",
             coinRadiusPx, scaleMmPerPx, (int)widthsMm.size(),
             meanW, maxW, minW, medianW, medianL);

    result = std::string(buf)
           + "diameters="  + joinDoubles(widthsMm)   + ";"
           + "widths="     + joinDoubles(widthsMm)   + ";"
           + "heights="    + joinDoubles(lengthsMm);


    return result.c_str();
  } catch (const std::exception &e) {
    LOGE("YOLO Exception: %s", e.what());
    result = std::string("error=") + e.what();
    return result.c_str();
  }
}

} // extern "C"
