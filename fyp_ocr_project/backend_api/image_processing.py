"""
image_processing.py
===================

OpenCV pre-processing for photographs of old printed books.

The pipeline turns a raw phone photo into:

* a **clean grayscale** image (shadow-normalised, denoised, deskewed) that is
  fed to the OCR models, and
* a **binary** image (black text on white) that is used for skew estimation,
  layout fallback and line segmentation.

Every geometric change (down-scaling + rotation) is recorded as a single 2x3
affine matrix so that bounding boxes found on the processed image can be mapped
back to the coordinates of the image the client uploaded.
"""

# naye type hints purane Python mein bhi chalein
from __future__ import annotations

# bytes ko file jaisa object banane ke liye (Pillow ke liye)
import io
# logging ke liye
import logging
# data rakhne wali chhoti classes ke liye
from dataclasses import dataclass, field
# type hints
from typing import List, Optional, Sequence, Tuple

# OpenCV - tasveer ka saara kaam
import cv2
# NumPy - tasveer pixels ki array
import numpy as np
# Pillow - photo kholna aur EXIF ke mutabiq ghumana
from PIL import Image, ImageFile, ImageOps

# is file ka logger
logger = logging.getLogger(__name__)

# Phone cameras (Samsung, iPhone) often save HEIC/HEIF; teach Pillow to read it.
# HEIC/HEIF photos (Samsung/iPhone) parhne ki koshish
try:
    # pillow_heif plugin load karna
    from pillow_heif import register_heif_opener
    # Pillow ko HEIC parhna sikhana
    register_heif_opener()
# plugin na ho to sirf warning, server phir bhi chalega
except ImportError:  # optional dependency
    # warning log mein likhna
    logger.warning("pillow-heif not installed: HEIC/HEIF photos cannot be decoded")

# (x1, y1, x2, y2) in pixels, x2/y2 exclusive.
# Box ka type: (x1, y1, x2, y2) pixels mein
Box = Tuple[int, int, int, int]


# --------------------------------------------------------------------------- #
# Loading
# --------------------------------------------------------------------------- #
# upload hue bytes ko BGR tasveer (NumPy array) mein badalna
def decode_image(data: bytes) -> np.ndarray:
    """Decode uploaded bytes into a BGR image.

    Phone cameras often store rotation in EXIF instead of rotating pixels, so
    the image is decoded with Pillow and ``exif_transpose`` is applied first.

    Raises:
        ValueError: if the bytes are not a readable image.
    """
    # pehli koshish: Pillow se normal tareeqe se kholna
    try:
        # kamyab ho to tasveer wapas
        return _decode_pil(data)
    # fail ho to error yaad rakhna
    except Exception as exc:  # Pillow raises several exception types
        # pehla error baad mein dikhane ke liye
        first_error = exc
    # Truncated file (photo not fully saved / synced on the phone, or an
    # interrupted transfer): decode the part that is there - the missing
    # bottom rows are grey - instead of rejecting the page.
    # doosri koshish: adhoori (truncated) file bhi kholne dena
    try:
        # Pillow ko adhoori file parhne ki ijazat
        ImageFile.LOAD_TRUNCATED_IMAGES = True
        # jitna hissa hai woh kholna
        image = _decode_pil(data)
        # log mein likhna ke file adhoori thi
        logger.warning("image is truncated (%d bytes): decoded the available part", len(data))
        # jo mila woh wapas
        return image
    # yeh bhi fail ho to aage
    except Exception:
        # kuch nahi karna
        pass
    # har haal mein setting wapas band karna
    finally:
        # adhoori file wali ijazat band
        ImageFile.LOAD_TRUNCATED_IMAGES = False
    # aakhri koshish: OpenCV se seedha decode
    image = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)  # last resort
    # OpenCV ne khol li to
    if image is not None:
        # tasveer wapas
        return image
    # kuch na chala to saaf error dena
    raise ValueError(f"Could not decode image: {first_error}") from first_error


# Pillow se photo kholna aur EXIF rotation lagana
def _decode_pil(data: bytes) -> np.ndarray:
    # bytes se Pillow image
    pil = Image.open(io.BytesIO(data))
    # EXIF ke mutabiq seedha karna aur RGB mein badalna
    pil = ImageOps.exif_transpose(pil).convert("RGB")
    # RGB ko OpenCV wale BGR mein badal kar wapas
    return cv2.cvtColor(np.asarray(pil), cv2.COLOR_RGB2BGR)


# kernel size ko taaq (odd) number banana
def _odd(value: int, minimum: int = 3) -> int:
    """Return ``value`` forced to an odd integer >= ``minimum`` (kernel sizes)."""
    # kam se kam 'minimum' ho
    value = max(int(value), minimum)
    # jift ho to 1 jor kar taaq banana
    return value if value % 2 == 1 else value + 1


# --------------------------------------------------------------------------- #
# 1. Denoising
# --------------------------------------------------------------------------- #
# camera ka noise aur kaghaz ke daane hatana
def denoise(gray: np.ndarray, strength: float = 7.0) -> np.ndarray:
    """Remove camera sensor noise and paper grain.

    Non-local means keeps stroke edges sharp, which matters for the thin
    connecting strokes and dots (nuqta) of Nastaliq/Naskh script.

    Args:
        gray: single-channel uint8 image.
        strength: filter strength ``h``; higher removes more noise but can
            erase faint diacritics. 5-10 works well for phone photos.
    """
    # strength 0 ho to kuch nahi karna
    if strength <= 0:
        # tasveer waisi hi wapas
        return gray
    # searchWindowSize 11 instead of OpenCV's default 21: ~3.5x faster
    # (cost grows with the window area) with no visible loss on text.
    # Non-local means denoising: kinare tez rehte hain, nuqte bachte hain
    return cv2.fastNlMeansDenoising(gray, None, h=float(strength),
                                    templateWindowSize=7, searchWindowSize=11)


# bohat chhote kaale dhabbe (specks) hatana
def remove_small_specks(binary: np.ndarray, min_area: int) -> np.ndarray:
    """Delete isolated black blobs smaller than ``min_area`` pixels.

    ``min_area`` must stay small: Urdu/Arabic dots are tiny connected
    components and must survive this step.
    """
    # ink wale pixels = 1, baaki 0
    ink = (binary == 0).astype(np.uint8)
    # jure hue kaale hisse (components) aur un ka size
    count, labels, stats, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    # jin components ka area min_area se kam hai
    small = np.where(stats[:, cv2.CC_STAT_AREA] < min_area)[0]
    # label 0 background hai, use nahi hatana
    small = small[small != 0]  # label 0 is the background
    # hatane ko kuch nahi
    if small.size == 0:
        # tasveer waisi hi wapas
        return binary
    # copy par kaam karna
    cleaned = binary.copy()
    # chhote dhabbon ko safaid (255) kar dena
    cleaned[np.isin(labels, small)] = 255
    # saaf tasveer wapas
    return cleaned


# lambi patli seedhi lakeerein hatana (page ke kinare, ruled lines)
def remove_line_artifacts(binary: np.ndarray, min_ratio: float = 15.0) -> np.ndarray:
    """Delete long, thin, straight components: page edges, book-fold
    shadows and printed ruling lines.

    These are not text, and a long vertical edge would otherwise glue every
    text line it touches into one block. Letters are safe: even a tall alef
    or a stretched kashida stroke is far from a 15:1 thin bar, and kashida is
    connected to its letters so the component is not a bare line.
    """
    # tasveer ka size
    h, w = binary.shape[:2]
    # ink wale pixels
    ink = (binary == 0).astype(np.uint8)
    # saare jure hue components
    count, labels, stats, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    # lakeer ki zyada se zyada motai
    max_thickness = max(6, min(h, w) // 100)
    # lakeer ki kam se kam lambai (chhoti side ka 5%)
    min_length = 0.05 * min(h, w)
    # hatane wale components ki list
    remove = []
    # har component (0 background ko chhod kar)
    for i in range(1, count):
        # component ki chaudai aur unchai
        cw, ch = stats[i, cv2.CC_STAT_WIDTH], stats[i, cv2.CC_STAT_HEIGHT]
        # patli side aur lambi side
        thin, length = min(cw, ch), max(cw, ch)
        # lamba, patla aur 15:1 se zyada lamba = lakeer
        if length >= min_length and thin <= max_thickness and length / max(thin, 1) >= min_ratio:
            # hatane ki list mein daalna
            remove.append(i)
    # kuch hatana nahi
    if not remove:
        # waisi hi wapas
        return binary
    # copy
    cleaned = binary.copy()
    # lakeeron ko safaid kar dena
    cleaned[np.isin(labels, remove)] = 255
    # saaf tasveer wapas
    return cleaned


# --------------------------------------------------------------------------- #
# 2. Shadow removal + adaptive binarisation
# --------------------------------------------------------------------------- #
# ghair barabar roshni aur saaye (shadow) hatana
def remove_shadows(gray: np.ndarray) -> np.ndarray:
    """Flatten uneven lighting (page curl shadows, yellowed paper).

    The paper background is estimated by dilating (removes dark text) and
    median-blurring the image; dividing it out leaves text on an evenly lit,
    near-white page. Faded ink gets stretched back to full contrast.
    """
    # tasveer ka size
    h, w = gray.shape[:2]
    # dilate kernel ka size (text mitane ke liye)
    dilate_k = _odd(min(h, w) // 150, minimum=7)
    # median blur ka size (background narm karne ke liye)
    blur_k = _odd(min(h, w) // 40, minimum=21)

    # dilate se kaala text mit jata hai, sirf kaghaz bachta hai
    background = cv2.dilate(gray, np.ones((dilate_k, dilate_k), np.uint8))
    # median blur se kaghaz ki roshni ka andaaza (background)
    background = cv2.medianBlur(background, blur_k)

    # gray / background, scaled to 0..255 (division avoids the halo that
    # plain subtraction produces around thick strokes).
    # tasveer ko background se divide karna: saaya hat jata hai
    normalized = cv2.divide(gray, background, scale=255)
    # 0-255 tak phaila kar contrast wapas laana
    return cv2.normalize(normalized, None, 0, 255, cv2.NORM_MINMAX)


# adaptive threshold: har hisse ka apna threshold, black/white tasveer
def adaptive_binarize(gray: np.ndarray, block_size: int | None = None,
                      c: int = 12) -> np.ndarray:
    """Local (adaptive) Gaussian thresholding.

    A global threshold fails on old books because brightness varies across
    the page; the adaptive threshold is computed per neighbourhood.

    Args:
        gray: shadow-normalised grayscale image.
        block_size: neighbourhood size (odd). Defaults to ~1/30 of the short
            side, which is a few text-line heights on a typical page photo.
        c: constant subtracted from the local mean; larger = less noise but
            thinner strokes.

    Returns:
        uint8 image with text = 0 (black) and background = 255 (white).
    """
    # tasveer ka size
    h, w = gray.shape[:2]
    # block size na diya ho to
    if block_size is None:
        # chhoti side ka 1/30 (kuch lines ki unchai)
        block_size = _odd(min(h, w) // 30, minimum=15)
    # OpenCV adaptive Gaussian threshold: text 0, background 255
    return cv2.adaptiveThreshold(gray, 255, cv2.ADAPTIVE_THRESH_GAUSSIAN_C,
                                 cv2.THRESH_BINARY, _odd(block_size), c)


# --------------------------------------------------------------------------- #
# 3. Deskewing
# --------------------------------------------------------------------------- #
# kisi angle par ghumane ke baad horizontal profile kitna tez hai
def _profile_score(ink: np.ndarray, angle: float) -> float:
    """Sharpness of the horizontal projection profile after rotating by ``angle``.

    When text lines are perfectly horizontal, rows alternate between "full of
    ink" and "empty", so the squared differences between neighbouring row sums
    are maximal.
    """
    # tasveer ka size
    h, w = ink.shape
    # is angle ka rotation matrix
    m = cv2.getRotationMatrix2D((w / 2, h / 2), angle, 1.0)
    # tasveer ghumana
    rotated = cv2.warpAffine(ink, m, (w, h), flags=cv2.INTER_NEAREST,
                             borderValue=0)
    # har row mein ink ka total (projection profile)
    profile = rotated.sum(axis=1, dtype=np.float64)
    # padosi rows ka farq jitna zyada, lines utni seedhi
    return float(np.sum(np.diff(profile) ** 2))


# page ka tilt (skew) naapna: pehle mota, phir bareek search
def estimate_skew_angle(binary: np.ndarray, max_angle: float = 15.0) -> float:
    """Estimate page tilt with a coarse-to-fine projection-profile search.

    Works on the binary image (text = 0). The image is down-scaled to ~1000 px
    wide for speed; angle precision is ~0.1 degrees.

    Returns:
        Angle in degrees to pass to :func:`deskew` (positive = rotate
        counter-clockwise). 0.0 if the image has almost no ink.
    """
    # ink wale pixels
    ink = (binary == 0).astype(np.uint8)
    # lagbhag khaali tasveer ho to tilt 0
    if ink.mean() < 0.002:  # blank crop: nothing to align
        # kuch seedha karna nahi
        return 0.0

    # speed ke liye ~1000 px tak chhota karna
    scale = min(1.0, 1000.0 / max(ink.shape))
    # agar chhota karna hai
    if scale < 1.0:
        # tasveer chhoti karna
        ink = cv2.resize(ink, None, fx=scale, fy=scale,
                         interpolation=cv2.INTER_AREA)

    # diye gaye range mein har angle ka score dekh kar sab se achha angle
    def search(center: float, span: float, step: float) -> float:
        # angles ki list
        angles = np.arange(center - span, center + span + 1e-9, step)
        # har angle ka score
        scores = [_profile_score(ink, float(a)) for a in angles]
        # sab se zyada score wala angle
        return float(angles[int(np.argmax(scores))])

    # mota search: -15 se +15 degree, 1 degree ke qadam
    coarse = search(0.0, max_angle, 1.0)
    # bareek search: us ke aas paas 0.1 degree ke qadam
    fine = search(coarse, 1.0, 0.1)
    # angle 2 decimal tak
    return round(fine, 2)


# tasveer ko angle par ghumana, canvas bara karke taake kone na katein
def deskew(image: np.ndarray, angle: float,
           border_value: int | Tuple[int, int, int] = 255
           ) -> Tuple[np.ndarray, np.ndarray]:
    """Rotate ``image`` by ``angle`` degrees, enlarging the canvas so no text
    is clipped at the corners.

    Returns:
        (rotated_image, 2x3 affine matrix mapping input -> output coordinates)
    """
    # tasveer ka size
    h, w = image.shape[:2]
    # rotation matrix
    m = cv2.getRotationMatrix2D((w / 2, h / 2), angle, 1.0)
    # cos aur sin (nayi chaudai/unchai ke liye)
    cos, sin = abs(m[0, 0]), abs(m[0, 1])
    # ghumai hui tasveer ki nayi chaudai
    new_w = int(round(h * sin + w * cos))
    # nayi unchai
    new_h = int(round(h * cos + w * sin))
    # tasveer ko naye canvas ke beech mein lana (x)
    m[0, 2] += new_w / 2 - w / 2
    # beech mein lana (y)
    m[1, 2] += new_h / 2 - h / 2
    # asal ghumao (cubic = smooth)
    rotated = cv2.warpAffine(image, m, (new_w, new_h), flags=cv2.INTER_CUBIC,
                             borderMode=cv2.BORDER_CONSTANT,
                             borderValue=border_value)
    # ghumai tasveer aur matrix (boxes wapas map karne ke liye)
    return rotated, m


# --------------------------------------------------------------------------- #
# Full pipeline
# --------------------------------------------------------------------------- #
# pre-processing ka poora result ek jagah
@dataclass
class PreprocessResult:
    """Everything the OCR pipeline needs from pre-processing."""

    # seedhi rangeen tasveer
    color: np.ndarray            # deskewed BGR image (for layout model)
    # seedhi saaf grayscale (OCR ke liye)
    gray: np.ndarray             # deskewed, cleaned grayscale (for OCR)
    # seedhi black/white (lines kaatne ke liye)
    binary: np.ndarray           # deskewed binary, text = 0 (for segmentation)
    # seedha karne mein kitna angle lagaya
    skew_angle: float            # degrees applied during deskew
    # upload hui asal photo ka size (chaudai, unchai)
    original_size: Tuple[int, int]  # (width, height) of the uploaded image
    # 2x3 affine: uploaded-image coords -> processed-image coords
    # matrix: asal photo ke coordinates ko saaf ki hui tasveer par le jata hai
    matrix: np.ndarray = field(repr=False, default_factory=lambda: np.eye(2, 3))
    # x positions of long vertical printed lines (page frame, fold)
    # lambi khari printed lakeeron ki x jagahein (page frame, fold)
    vertical_rules: List[int] = field(default_factory=list)
    # y positions of long horizontal printed lines (section separators)
    # lambi leti printed lakeeron ki y jagahein (section alag karne wali)
    horizontal_rules: List[int] = field(default_factory=list)

    # saaf tasveer ke box ko asal upload hui photo ke coordinates mein wapas le jana
    def to_original(self, box: Box) -> Box:
        """Map a box on the processed image back to the uploaded image.

        The four corners are transformed by the inverse affine and the
        axis-aligned bounding rectangle is returned, clipped to the image.
        """
        # box ke kinare
        x1, y1, x2, y2 = box
        # ulta (inverse) matrix
        inv = cv2.invertAffineTransform(self.matrix)
        # box ke charon kone
        corners = np.array([[x1, y1], [x2, y1], [x2, y2], [x1, y2]],
                           dtype=np.float64)
        # kone ulte matrix se asal photo par
        mapped = corners @ inv[:, :2].T + inv[:, 2]
        # asal photo ka size
        w, h = self.original_size
        # naya box: sab se chhote x,y
        ox1, oy1 = np.floor(mapped.min(axis=0)).astype(int)
        # sab se bare x,y
        ox2, oy2 = np.ceil(mapped.max(axis=0)).astype(int)
        # box ko photo ki hadd ke andar rakh kar wapas
        return (int(np.clip(ox1, 0, w)), int(np.clip(oy1, 0, h)),
                int(np.clip(ox2, 0, w)), int(np.clip(oy2, 0, h)))


# --------------------------------------------------------------------------- #
# Page orientation (0 / 90 / 180 / 270 degrees)
# --------------------------------------------------------------------------- #
# tasveer ko 90 degree ke qadmon mein ghumana (aur matrix)
def rotate90(image: np.ndarray, k: int) -> Tuple[np.ndarray, np.ndarray]:
    """Rotate by ``k`` quarter turns counter-clockwise (like ``np.rot90``).

    Returns:
        (rotated_image, 2x3 affine mapping input -> output coordinates),
        using pixel-edge coordinates so exclusive box edges map exactly.
    """
    # k ko 0-3 tak rakhna
    k %= 4
    # tasveer ka size
    h, w = image.shape[:2]
    # shuru mein identity matrix (koi tabdeeli nahi)
    m = np.array([[1, 0, 0], [0, 1, 0], [0, 0, 1]], dtype=np.float64)
    # har 90 degree ghumao ke liye
    for _ in range(k):
        # One CCW quarter turn of a (w x h) image: (x, y) -> (y, w - x).
        # ek ghumao ka matrix
        step = np.array([[0, 1, 0], [-1, 0, w], [0, 0, 1]], dtype=np.float64)
        # pichle matrix ke saath jorna
        m = step @ m
        # ghumane ke baad chaudai aur unchai badal jati hain
        w, h = h, w
    # ghumai hui tasveer aur 2x3 matrix
    return np.ascontiguousarray(np.rot90(image, k)), m[:2]


# page ka rukh (orientation) jaanchne ke liye jaldi wali chhoti black/white tasveer
def quick_binary(image_bgr: np.ndarray, max_side: int = 1200
                 ) -> Tuple[np.ndarray, np.ndarray]:
    """Fast, low-resolution (gray, binary) pair for orientation checks.

    Skips denoising (the slow step); good enough to find text lines.
    """
    # max 1200 px tak chhota karne ka scale
    scale = min(1.0, max_side / float(max(image_bgr.shape[:2])))
    # tasveer chhoti karna (zaroorat ho to)
    small = cv2.resize(image_bgr, None, fx=scale, fy=scale,
                       interpolation=cv2.INTER_AREA) if scale < 1.0 else image_bgr
    # grayscale + saaye hatana
    gray = remove_shadows(cv2.cvtColor(small, cv2.COLOR_BGR2GRAY))
    # black/white + halki blur + lakeerein hatana
    binary = remove_line_artifacts(cv2.medianBlur(adaptive_binarize(gray), 3))
    # dono wapas
    return gray, binary


# lambi khari printed lakeerein dhoondna (saath wale page ko alag karne ke liye)
def find_vertical_rules(binary: np.ndarray, min_fraction: float = 0.35) -> List[int]:
    """x positions of long vertical printed lines (page frames, column rules,
    the book's fold).

    They are used to tell the main page apart from text of the facing page
    that is visible at the edge of the photo. Must run before
    :func:`remove_line_artifacts`, which deletes these lines.
    """
    # tasveer ka size
    h, w = binary.shape[:2]
    # ink ko 255 (safaid) banana taake morphology chale
    ink = (binary == 0).astype(np.uint8) * 255
    # Keep only long vertical runs of ink.
    # lamba khara kernel: sirf lambi khari lakeerein bachein
    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (1, max(15, h // 12)))
    # morphology open: chhoti cheezein mit jati hain
    vertical = cv2.morphologyEx(ink, cv2.MORPH_OPEN, kernel)
    # bachi hui lakeeron ke components
    count, _, stats, _ = cv2.connectedComponentsWithStats(vertical, connectivity=8)
    # lakeer ki zyada se zyada motai
    max_thickness = max(8, w // 60)
    # lakeeron ki x jagahein
    rules = []
    # har component
    for i in range(1, count):
        # x, chaudai aur unchai
        x, _, cw, ch = stats[i, :4]
        # kaafi lambi aur patli ho to lakeer hai
        if ch >= min_fraction * h and cw <= max_thickness:
            # lakeer ka beech wala x
            rules.append(int(x + cw // 2))
    # bayein se daayein tarteeb mein
    return sorted(rules)


# lambi leti printed lakeerein dhoondna (block ki hadd)
def find_horizontal_rules(binary: np.ndarray, min_fraction: float = 0.2) -> List[int]:
    """y positions of long horizontal printed lines (e.g. the rule between a
    translation and its footnotes). Used as block boundaries; must run before
    :func:`remove_line_artifacts`, which deletes these lines."""
    # tasveer ka size
    h, w = binary.shape[:2]
    # ink ko 255 banana
    ink = (binary == 0).astype(np.uint8) * 255
    # lamba leta kernel
    kernel = cv2.getStructuringElement(cv2.MORPH_RECT, (max(15, w // 12), 1))
    # sirf lambi leti lakeerein bachein
    horizontal = cv2.morphologyEx(ink, cv2.MORPH_OPEN, kernel)
    # un ke components
    count, _, stats, _ = cv2.connectedComponentsWithStats(horizontal, connectivity=8)
    # zyada se zyada motai
    max_thickness = max(8, h // 60)
    # lakeeron ki y jagahein
    rules = []
    # har component
    for i in range(1, count):
        # y, chaudai, unchai
        _, y, cw, ch = stats[i, :4]
        # kaafi chaudi aur patli ho to lakeer
        if cw >= min_fraction * w and ch <= max_thickness:
            # lakeer ka beech wala y
            rules.append(int(y + ch // 2))
    # upar se neeche tarteeb
    return sorted(rules)


# poori safai ki pipeline: ghumana, size, denoise, saaye, tilt, black/white
def preprocess(image_bgr: np.ndarray, *, max_side: int = 2400,
               min_side: int = 1600,
               denoise_strength: float = 7.0,
               max_skew: float = 15.0,
               quarter_turns: int = 0,
               skew_angle: Optional[float] = None) -> PreprocessResult:
    """Run the full cleaning pipeline on one uploaded image.

    Steps:
        0. Undo a 90/180/270 degree page rotation (``quarter_turns`` CCW,
           decided by the caller - see OcrPipeline).
        1. Resize: down-scale very large photos (keeps latency predictable)
           and up-scale small ones (e.g. photos compressed by a messaging
           app) so the long side is between ``min_side`` and ``max_side``.
        2. Grayscale + non-local-means denoising.
        3. Shadow / illumination normalisation.
        4. Adaptive binarisation -> skew estimation.
        5. Rotate colour + grayscale images by the estimated angle.
        6. Re-binarise the straightened image, note page-frame lines, remove
           specks and lines.

    ``skew_angle``: use this angle instead of estimating it (the caller
    measured the tilt of the detected text lines, see OcrPipeline).
    """
    # asal photo ka size
    orig_h, orig_w = image_bgr.shape[:2]

    # 0. Quarter-turn rotation (recorded in the affine matrix).
    # 0. page ko 90/180/270 ghumana (agar kaha gaya ho)
    image_bgr, turn_m = rotate90(image_bgr, quarter_turns)

    # 1. Resize (recorded in the affine matrix).
    # 1. sab se lambi side
    long_side = float(max(orig_h, orig_w))
    # bari photo chhoti, chhoti photo bari: lambi side min_side aur max_side ke beech
    scale = max_side / long_side if long_side > max_side else \
        (min_side / long_side if long_side < min_side else 1.0)
    # agar size badalna hai
    if scale != 1.0:
        # resize (chhota karne mein AREA, bara karne mein CUBIC)
        image_bgr = cv2.resize(image_bgr, None, fx=scale, fy=scale,
                               interpolation=cv2.INTER_AREA if scale < 1.0 else cv2.INTER_CUBIC)
    # size badalne ka matrix
    scale_m = np.array([[scale, 0, 0], [0, scale, 0]], dtype=np.float64)

    # 2-3. Clean grayscale.
    # 2. grayscale
    gray = cv2.cvtColor(image_bgr, cv2.COLOR_BGR2GRAY)
    # noise hatana
    gray = denoise(gray, denoise_strength)
    # 3. saaye hatana
    gray = remove_shadows(gray)

    # 4. Estimate skew on a first binarisation.
    # 4. tilt naapna (ya jo angle diya gaya woh lena)
    angle = estimate_skew_angle(adaptive_binarize(gray), max_skew) if skew_angle is None \
        else round(float(skew_angle), 2)

    # 5. Straighten.
    # 5. tilt 0.1 degree se zyada ho to seedha karna
    if abs(angle) >= 0.1:
        # grayscale seedhi karna
        gray, rot_m = deskew(gray, angle, border_value=255)
        # rangeen bhi seedhi karna
        color, _ = deskew(image_bgr, angle, border_value=(255, 255, 255))
    # warna
    else:
        # kuch nahi ghumana: identity matrix
        angle, rot_m, color = 0.0, np.array([[1, 0, 0], [0, 1, 0]], np.float64), image_bgr

    # 6. Final binary image + speck removal (area threshold scales with size
    #    but stays well below the area of a printed dot).
    # 6. aakhri black/white tasveer
    binary = adaptive_binarize(gray)
    # halki median blur (kinare saaf)
    binary = cv2.medianBlur(binary, 3)
    # dhabbe ka max area tasveer ke size ke mutabiq (nuqte se kaafi chhota)
    min_area = max(3, int(gray.shape[0] * gray.shape[1] / 1_500_000))
    # chhote dhabbe hatana
    binary = remove_small_specks(binary, min_area)
    # khari lakeerein yaad rakhna (hatane se pehle)
    rules = find_vertical_rules(binary)
    # leti lakeerein yaad rakhna
    h_rules = find_horizontal_rules(binary)
    # phir lakeerein hatana
    binary = remove_line_artifacts(binary)

    # Compose quarter-turn, then scale, then deskew: p' = R * (S * (T * p))
    # teeno tabdeeliyon (ghumao, size, tilt) ka ek matrix
    full = (np.vstack([rot_m, [0, 0, 1]]) @ np.vstack([scale_m, [0, 0, 1]])
            @ np.vstack([turn_m, [0, 0, 1]]))
    # debug log
    logger.debug("preprocess: scale=%.3f angle=%.2f size=%s", scale, angle,
                 gray.shape[::-1])
    # saara result ek object mein wapas
    return PreprocessResult(color=color, gray=gray, binary=binary,
                            skew_angle=angle, original_size=(orig_w, orig_h),
                            matrix=full[:2], vertical_rules=rules,
                            horizontal_rules=h_rules)


# --------------------------------------------------------------------------- #
# Helpers used by the OCR pipeline
# --------------------------------------------------------------------------- #
# tasveer se box ka hissa kaatna (thoda pad ke saath)
def crop(image: np.ndarray, box: Box, pad: int = 0) -> np.ndarray:
    """Crop ``box`` (optionally padded) from ``image``, clipped to its bounds."""
    # tasveer ka size
    h, w = image.shape[:2]
    # box ke kinare
    x1, y1, x2, y2 = box
    # hadd ke andar rehte hue kaatna
    return image[max(0, y1 - pad):min(h, y2 + pad),
                 max(0, x1 - pad):min(w, x2 + pad)]


# saari ink ko gherne wala sab se chhota box
def ink_bounds(binary: np.ndarray) -> Box | None:
    """Tight bounding box around all ink in a binary image (None if blank)."""
    # kaale pixels ki jagahein
    ys, xs = np.where(binary == 0)
    # koi ink nahi
    if ys.size == 0:
        # to None
        return None
    # sab se chhote aur bare x/y se box
    return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


# ek block ko leti lines (bands) mein todna
def segment_lines(binary: np.ndarray, min_line_height: int = 8
                  ) -> List[Tuple[int, int]]:
    """Split a text block into horizontal line bands.

    Uses a smoothed horizontal projection profile. Nastaliq lines overlap
    vertically (descenders of one line reach into the next), so:

    * the cut threshold is relative to the profile peak, not zero, and
    * thin bands (usually detached dots / diacritics) are merged into the
      nearest real line.

    Args:
        binary: block image, text = 0.
        min_line_height: bands shorter than this are never kept on their own.

    Returns:
        List of (y_top, y_bottom) sorted top-to-bottom. Empty if no ink.
    """
    # ink = 1
    ink = (binary == 0).astype(np.float32)
    # har row ka ink total (profile)
    profile = ink.sum(axis=1)
    # koi ink nahi
    if profile.max() <= 0:
        # khaali list
        return []

    # Smooth with a window of roughly a third of a typical line height.
    # smooth karne ki window (line ki unchai ka ~1/3)
    win = max(3, binary.shape[0] // 60)
    # profile smooth karna
    profile = np.convolve(profile, np.ones(win) / win, mode="same")

    # threshold: sab se oonchi chotti ka 12%
    threshold = 0.12 * profile.max()
    # kaunsi rows text wali hain
    is_text = profile > threshold

    # lines (bands) ki list
    bands: List[List[int]] = []
    # abhi chalti band ka shuru
    start = None
    # har row
    for y, flag in enumerate(is_text):
        # text shuru hua
        if flag and start is None:
            # band ka shuru yaad rakhna
            start = y
        # text khatam hua
        elif not flag and start is not None:
            # band poori - list mein
            bands.append([start, y])
            # nayi band ke liye tayyar
            start = None
    # aakhir tak text tha
    if start is not None:
        # aakhri band band karna
        bands.append([start, len(is_text)])
    # koi band nahi
    if not bands:
        # khaali
        return []

    # Merge thin bands (diacritics) into their nearest neighbour.
    # har band ki unchai
    heights = [b[1] - b[0] for b in bands]
    # darmiyani (median) unchai
    median_h = float(np.median(heights))
    # is se patli band akeli nahi rahegi
    min_keep = max(min_line_height, 0.4 * median_h)
    # jori hui bands
    merged: List[List[int]] = []
    # har band
    for band in bands:
        # kaafi moti ho ya pehli ho to alag rakhna
        if band[1] - band[0] >= min_keep or not merged:
            # list mein
            merged.append(band)
        # warna
        else:
            # patli band (nuqte/harakat) upar wali line se jorna
            merged[-1][1] = band[1]  # attach to the line above
    # A thin first band may still be alone: attach it to the next line.
    # pehli band akeli patli ho to
    if len(merged) > 1 and merged[0][1] - merged[0][0] < min_keep:
        # use agli line se jorna
        merged[1][0] = merged[0][0]
        # pehli hatana
        merged.pop(0)

    # Grow each band halfway into the gap on each side so ascenders,
    # descenders and dots that fell below the threshold are included.
    # aakhri result
    result: List[Tuple[int, int]] = []
    # tasveer ki unchai
    height = binary.shape[0]
    # har line
    for i, (top, bottom) in enumerate(merged):
        # pichli line ka neecha kinara
        prev_bottom = merged[i - 1][1] if i > 0 else 0
        # agli line ka upar ka kinara
        next_top = merged[i + 1][0] if i + 1 < len(merged) else height
        # upar khaali jagah ka aadha hissa line mein shamil
        top = max(0, top - max(2, (top - prev_bottom) // 2 + 2))
        # neeche bhi aadha hissa
        bottom = min(height, bottom + max(2, (next_top - bottom) // 2 + 2))
        # line jorna
        result.append((top, bottom))
    # saari lines wapas
    return result


# LineCut: curved_lines ki dhoondi hui ek line - box aur upar/neeche ke curved cuts
@dataclass
class LineCut:
    """One printed line found by :func:`curved_lines`: its box and the
    curved cuts above and below it (a y for every column from ``x0`` on)."""

    # line ka box
    box: Box
    # cuts kis column (x) se shuru hote hain
    x0: int
    # har column ke liye upar wala cut (y)
    top: np.ndarray
    # har column ke liye neeche wala cut (y)
    bottom: np.ndarray

    # line ka crop: cuts se bahar ki har cheez kaghaz ke rang se mita di jati hai
    def crop(self, gray: np.ndarray, pad: int = 4) -> np.ndarray:
        """Grayscale crop of the line; whatever lies outside its cuts (the
        harakat and letters of the lines above and below that reach into the
        box of a curved line) is painted over with the paper colour."""
        # box ke kinare
        x1, y1, x2, y2 = self.box
        # box ka hissa kaat kar copy
        part = gray[y1:y2, x1:x2].copy()
        # khaali crop ho to
        if part.size == 0:
            # sirf safaid border laga kar wapas
            return cv2.copyMakeBorder(part, pad, pad, pad, pad, cv2.BORDER_CONSTANT, value=255)
        # har column ke liye cuts ki array mein index
        cols = np.clip(np.arange(x1, x2) - self.x0, 0, len(self.top) - 1)
        # har row ka asal y
        rows = np.arange(y2 - y1)[:, None] + y1
        # kaunse pixels upar wale cut se upar ya neeche wale se neeche hain
        outside = (rows < self.top[cols][None, :]) | (rows > self.bottom[cols][None, :])
        # kaghaz ka rang (90th percentile = halka rang)
        paper = int(np.percentile(part, 90))
        # bahar wale pixels ko kaghaz ke rang se bharna (padosi lines ke harakat hat jate hain)
        part[outside] = paper
        # chaaron taraf thoda border laga kar wapas
        return cv2.copyMakeBorder(part, pad, pad, pad, pad, cv2.BORDER_CONSTANT, value=paper)


# dynamic programming: bayein se daayein sab se sasta (kam ink wala) raasta - do lines ke beech ka cut
def _seam(cost: np.ndarray, lo: np.ndarray, hi: np.ndarray, step: int = 3) -> np.ndarray:
    """Cheapest left-to-right path through ``cost`` (dynamic programming),
    staying between rows ``lo`` and ``hi`` of every column; it may move one
    row up or down every ``step`` columns. Returns a row per column."""
    # cost tasveer ka size
    h, w = cost.shape
    # neeche ki hadd tasveer ke andar
    lo = np.clip(lo, 0, h - 1).astype(int)
    # upar ki hadd, kam se kam lo+1
    hi = np.clip(hi, lo + 1, h).astype(int)
    # teen teen columns ko ek qadam maan kar kitne qadam
    n = w // step
    # bohat patli region
    if n < 2:
        # to seedha beech wala raasta
        return ((lo + hi) // 2).astype(int)
    # har qadam ke columns ka max cost
    c = cost[:, :n * step].reshape(h, n, step).max(axis=2)
    # har qadam par hadd
    lo_s, hi_s = lo[:n * step:step], hi[:n * step:step]
    # row numbers
    rows = np.arange(h)[:, None]
    # In white space, keep to the middle between the two lines.
    # khaali jagah mein beech mein rehne ke liye halki si cost
    c = c + 0.003 * np.abs(rows - (lo_s + hi_s)[None, :] / 2)
    # hadd se bahar jaana mana (bohat bari cost)
    c[(rows < lo_s[None, :]) | (rows >= hi_s[None, :])] = 1e9
    # pehle column ki jama cost
    acc = c[:, 0].copy()
    # har cell ka pichla qadam yaad rakhne ke liye
    back = np.zeros((h, n), dtype=np.int32)
    # row indexes
    idx = np.arange(h)
    # har agle column ke liye
    for j in range(1, n):
        # teen raaste: upar se, seedha, neeche se
        moves = np.vstack([np.r_[np.inf, acc[:-1]], acc, np.r_[acc[1:], np.inf]])
        # sab se sasta raasta
        k = moves.argmin(axis=0)
        # kahan se aaye, yaad rakhna
        back[:, j] = idx + k - 1
        # jama cost update
        acc = moves[k, idx] + c[:, j]
    # aakhri raasta
    path = np.zeros(n, dtype=np.int32)
    # aakhri column mein sab se sasti row
    path[-1] = int(acc.argmin())
    # peeche ki taraf chalte hue
    for j in range(n - 1, 0, -1):
        # raasta wapas banana (backtrack)
        path[j - 1] = back[path[j], j]
    # har qadam ko teen columns tak phailana
    ys = np.repeat(path, step)
    # aakhir tak poora karke har column ki row wapas
    return np.r_[ys, np.full(w - len(ys), ys[-1])].astype(int)


# region ki printed lines ko un ke mod (curve) ke saath dhoondna - project ka apna algorithm
def curved_lines(binary: np.ndarray, region: Box, pitch: float) -> List[LineCut]:
    """The printed lines inside ``region`` of a page, following their curve.

    Made for Quran / Arabic lines with large harakat on a curved book page,
    where straight boxes (detector, projection bands) cut through two lines:

    1. letter bodies only: small marks (harakat, dots) and printed rules are
       left out of the line finding;
    2. the region is cut into vertical strips; in each strip the projection
       profile's peaks are the line centres, and peaks of neighbouring strips
       are chained into lines (so a line may rise or fall across the page);
    3. between two neighbouring lines the cheapest path through the white
       space (dynamic programming) is the cut - it goes round harakat;
    4. each line's box is the ink between its two cuts.

    ``pitch``: rough line pitch in pixels (refined here from the page itself).
    Returns the lines top to bottom (boxes on ``binary``)."""
    # region ke kinare
    x0, y0, x1, y1 = region
    # region ki ink (1 = ink)
    ink = (binary[y0:y1, x0:x1] == 0).astype(np.uint8)
    # region ka size
    h, w = ink.shape
    # bohat chhoti region ya line ka faasla
    if h < 8 or w < 8 or pitch <= 4:
        # kuch nahi
        return []
    # jure hue ink components
    _, labels, stats, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    # lambi patli leti lakeer ya bohat oonchi cheez = text nahi (rule)
    rule = ((stats[:, 2] >= 0.8 * w) & (stats[:, 3] < 0.15 * pitch)) | (stats[:, 3] > 2.5 * pitch)
    # background bhi text nahi
    rule[0] = True
    # sirf asli text wali ink
    clean = (~rule)[labels].astype(np.uint8) * ink

    # sirf huroof ke jism (body): chhote harakat aur nuqte nikaal kar
    def letter_bodies(p: float) -> np.ndarray:
        # kaafi ooncha ya chaura component = harf ka jism
        big = (stats[:, 3] >= 0.28 * p) | (stats[:, 2] >= 0.6 * p)
        # un ki tasveer
        return (big & ~rule)[labels].astype(np.float32)

    # region ko lagbhag 1.5 line jitni chaudi khari pattiyon (strips) mein kaatna
    def strip_edges(p: float) -> np.ndarray:
        # pattiyon ke kinare
        return np.linspace(0, w, max(2, int(round(w / (1.5 * p)))) + 1).astype(int)

    # The true pitch: strongest repeat of the strips' profiles near ``pitch``.
    # huroof ke jism
    body = letter_bodies(pitch)
    # autocorrelation ka total
    auto = np.zeros(h)
    # pattiyon ke kinare
    edges = strip_edges(pitch)
    # har patti
    for a, b in zip(edges, edges[1:]):
        # patti ka horizontal profile
        p = body[:, a:b].sum(axis=1)
        # average hata dena
        p = p - p.mean()
        # profile ka apne aap se correlation (line ka asal faasla dhoondne ke liye)
        auto += np.correlate(p, p, "full")[h - 1:]
    # kis range mein faasla dhoondna hai
    lo, hi = int(0.6 * pitch), min(h - 1, int(1.8 * pitch))
    # correlation ki chottiyan (peaks)
    lags = [k for k in range(lo + 1, hi) if auto[k] >= auto[k - 1] and auto[k] >= auto[k + 1]]
    # agar mili to
    if lags:
        # sab se taqatwar chotti = asal line faasla (pitch)
        pitch = float(max(lags, key=lambda k: auto[k]))
        # naye pitch se huroof ke jism dobara
        body = letter_bodies(pitch)

    # Line centres per strip, chained across the strips (right to left).
    # smooth karne ki window (taaq)
    win = max(3, int(pitch * 0.25)) | 1
    # naye pitch ke saath pattiyon ke kinare
    edges = strip_edges(pitch)
    # har line ka track: (x, y) points
    tracks: List[List[Tuple[float, int]]] = []
    # pattiyan daayein se bayein
    for s in range(len(edges) - 2, -1, -1):
        # patti ke kinare
        a, b = edges[s], edges[s + 1]
        # patti ka smooth profile
        prof = np.convolve(body[:, a:b].sum(axis=1), np.ones(win) / win, mode="same")
        # sab se oonchi value
        top = prof.max()
        # khaali patti
        if top <= 0:
            # chhod do
            continue
        # profile ki chottiyan jo kaafi oonchi hon = line ke center
        cand = [y for y in range(1, h - 1)
                if prof[y] >= prof[y - 1] and prof[y] > prof[y + 1] and prof[y] > 0.25 * top]
        # chuni hui chottiyan
        peaks: List[int] = []
        # oonchi chotti pehle
        for y in sorted(cand, key=lambda y: -prof[y]):
            # dusri chotti se kaafi door ho to
            if all(abs(y - q) > 0.55 * pitch for q in peaks):
                # rakh lo
                peaks.append(y)
        # patti ka beech wala x aur is patti mein istemal hue tracks
        xc, taken = (a + b) / 2, set()
        # har chotti upar se neeche
        for y in sorted(peaks):
            # sab se qareeb track dhoondna (0.4 pitch ke andar)
            best, best_d = None, 0.4 * pitch
            # har track
            for i, t in enumerate(tracks):
                # track ke aakhri y se faasla
                d = abs(t[-1][1] - y)
                # abhi istemal na hua ho aur zyada qareeb ho
                if i not in taken and d < best_d:
                    # yeh best hai
                    best, best_d = i, d
            # koi track nahi mila
            if best is None:
                # nayi line shuru
                tracks.append([(xc, y)])
                # us ka index
                best = len(tracks) - 1
            # warna
            else:
                # us line mein point jorna
                tracks[best].append((xc, y))
            # is patti mein yeh track istemal ho gaya
            taken.add(best)
    # koi line nahi mili
    if not tracks:
        # khaali
        return []
    # lines ko upar se neeche tarteeb
    tracks.sort(key=lambda t: float(np.mean([y for _, y in t])))
    # har column ka x
    xs = np.arange(w)
    # har line ka center har column par (interpolation)
    centres = [np.interp(xs, [x for x, _ in sorted(t)], [y for _, y in sorted(t)]) for t in tracks]

    # cost = blur ki hui ink (ink se guzarna mehnga)
    cost = cv2.GaussianBlur(ink.astype(np.float32), (0, 0), 2)
    # do padosi lines ke beech sab se sasta raasta (cut)
    cuts = [_seam(cost, np.minimum(a + 0.15 * pitch, (a + b) / 2),
                  np.maximum(b - 0.15 * pitch, (a + b) / 2 + 1))
            for a, b in zip(centres, centres[1:])]

    # row numbers
    rows = np.arange(h)[:, None]
    # mili hui lines
    found = []
    # har line
    for i, c in enumerate(centres):
        # upar wala cut (pehli line ke liye center se 0.8 pitch upar)
        top = cuts[i - 1] if i else np.maximum(0, c - 0.8 * pitch).astype(int)
        # neeche wala cut (aakhri line ke liye center se 0.8 pitch neeche)
        bottom = cuts[i] if i < len(cuts) else np.minimum(h - 1, c + 0.8 * pitch).astype(int)
        # do cuts ke beech wale pixels
        mine = (rows >= top[None, :]) & (rows <= bottom[None, :])
        # un mein asli ink
        ys, xs_ = np.nonzero(clean * mine)
        # bohat kam ink
        if len(ys) < 20:
            # line nahi - chhodo
            continue
        # ink ko gherne wala box (poore page ke coordinates mein)
        box = (x0 + int(xs_.min()), y0 + int(ys.min()),
               x0 + int(xs_.max()) + 1, y0 + int(ys.max()) + 1)
        # line ki jism wali ink ki miqdaar aur LineCut
        found.append((float((body * mine).sum()), LineCut(box, x0, top + y0, bottom + y0)))
    # kuch nahi mila
    if not found:
        # khaali
        return []
    # Leftovers that are no line: a row of marks, a page number, a frame corner.
    # aam line mein kitni ink hoti hai
    typical = float(np.median([s for s, _ in found]))
    # sirf asli lines rakhna (bachi hui nishaniyan, page number hatana)
    return [cut for s, cut in found
            if s >= 0.25 * typical and cut.box[3] - cut.box[1] >= 0.4 * pitch]


# sirf OpenCV se paragraph jaise hisse dhoondna (fallback)
def detect_paragraphs(binary: np.ndarray, gap_ratio: float = 0.8) -> List[Box]:
    """Find paragraph-like regions with OpenCV only (no ML model).

    1. **Text lines**: ink is smeared horizontally so the words of a line join
       up; each resulting component is a line fragment.
    2. **Row merge**: fragments that sit on the same row (a bullet dot and its
       text, words separated by wide justified gaps, detached dots/diacritics
       above or below a line) are merged into one line box.
    3. **Paragraph grouping**: consecutive lines are put in the same paragraph
       when the vertical gap between them is smaller than
       ``gap_ratio`` x the median line height and they overlap horizontally.
       A larger gap starts a new paragraph / list / title block.

    Args:
        binary: page image, text = 0.
        gap_ratio: paragraph break threshold relative to line height.

    Returns:
        Paragraph boxes (x1, y1, x2, y2), unordered.
    """
    # tasveer ka size
    h, w = binary.shape[:2]
    # ink = 255
    ink = (binary == 0).astype(np.uint8) * 255
    # koi ink nahi
    if cv2.countNonZero(ink) == 0:
        # khaali
        return []

    # 1. Line fragments.
    # leti smear ki chaudai
    kx = max(9, w // 40)
    # ink ko leta phailana taake ek line ke alfaaz jur jayen
    smeared = cv2.dilate(ink, cv2.getStructuringElement(cv2.MORPH_RECT, (kx, 3)))
    # jure hisson ke contours
    contours, _ = cv2.findContours(smeared, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    # line ke tukde
    frags = []
    # har contour
    for c in contours:
        # us ka box
        x, y, bw, bh = cv2.boundingRect(c)
        # Undo the dilation margin; drop hair-thin artefacts (page edges,
        # rotation borders) that are not text.
        # phailao ka asar wapas hatana
        x1, x2 = x + kx // 2, x + bw - kx // 2
        # bohat patli cheezein (kinare) text nahi
        if x2 - x1 < 3 or bh < 3 or (bh < 6 and x2 - x1 > 20 * bh):
            # chhodo
            continue
        # tukda list mein
        frags.append([x1, y, x2, y + bh])
    # koi tukda nahi
    if not frags:
        # khaali
        return []

    # tukdon ki unchaiyan
    heights = sorted(f[3] - f[1] for f in frags)
    # Median of the taller half = typical line height (dots are tiny fragments).
    # oonche aadhe ka median = aam line ki unchai
    line_h = float(np.median(heights[len(heights) // 2:]))

    # 2. Merge fragments on the same row.
    # tukdon ko upar se neeche
    frags.sort(key=lambda f: (f[1] + f[3]) / 2)
    # jori hui lines
    lines: List[List[int]] = []
    # har tukda
    for f in frags:
        # abhi jora nahi
        merged = False
        # har line se milana
        for ln in lines:
            # khari overlap
            v_overlap = min(ln[3], f[3]) - max(ln[1], f[1])
            # leta faasla (overlap ho to manfi)
            h_gap = max(ln[0], f[0]) - min(ln[2], f[2])   # < 0 when overlapping
            # tukde ki unchai
            fh = f[3] - f[1]
            # chhota tukda = nuqta / haraka / bullet
            small = fh < 0.5 * line_h                      # dot / diacritic / bullet
            # ek hi row mein hai?
            same_row = v_overlap > 0.5 * min(fh, ln[3] - ln[1])
            # same row ya qareeb ka chhota tukda, aur zyada door nahi
            if (same_row or (small and v_overlap > -0.4 * line_h)) and h_gap < 4 * line_h:
                # line ka box bara karke tukda shamil
                ln[:] = [min(ln[0], f[0]), min(ln[1], f[1]), max(ln[2], f[2]), max(ln[3], f[3])]
                # jur gaya
                merged = True
                # aage nahi dekhna
                break
        # kisi se nahi jura
        if not merged:
            # nayi line
            lines.append(list(f))
    # bohat patli lines nikaalna
    lines = [ln for ln in lines if ln[3] - ln[1] >= 0.35 * line_h]
    # upar se neeche
    lines.sort(key=lambda ln: ln[1])

    # 3. Group lines into paragraphs by vertical gap.
    # paragraphs
    paragraphs: List[List[int]] = []
    # har line
    for ln in lines:
        # pehle se paragraph hai
        if paragraphs:
            # aakhri paragraph
            p = paragraphs[-1]
            # paragraph aur line ka khara faasla
            gap = ln[1] - p[3]
            # leta overlap
            h_overlap = min(p[2], ln[2]) - max(p[0], ln[0])
            # faasla chhota aur overlap ho to
            if gap < gap_ratio * line_h and h_overlap > 0:
                # line ko paragraph mein shamil
                p[:] = [min(p[0], ln[0]), min(p[1], ln[1]), max(p[2], ln[2]), max(p[3], ln[3])]
                # agli line
                continue
        # warna naya paragraph
        paragraphs.append(list(ln))
    # boxes ki list wapas
    return [tuple(p) for p in paragraphs]


# do boxes ka overlap / chhote box ka area
def boxes_overlap_ratio(a: Box, b: Box) -> float:
    """Intersection area divided by the area of the smaller box."""
    # overlap ki chaudai
    ix = max(0, min(a[2], b[2]) - max(a[0], b[0]))
    # overlap ki unchai
    iy = max(0, min(a[3], b[3]) - max(a[1], b[1]))
    # overlap ka area
    inter = ix * iy
    # chhote box ka area
    smaller = min((a[2] - a[0]) * (a[3] - a[1]), (b[2] - b[0]) * (b[3] - b[1]))
    # nisbat (ratio) wapas
    return inter / smaller if smaller > 0 else 0.0


# saare boxes ko gherne wala sab se chhota box
def union_box(boxes: Sequence[Box]) -> Box:
    """Smallest box containing all ``boxes``."""
    # sab ke min aur max kinare
    return (min(b[0] for b in boxes), min(b[1] for b in boxes),
            max(b[2] for b in boxes), max(b[3] for b in boxes))
