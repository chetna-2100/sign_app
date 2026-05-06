# train_sign_model.py
# ═══════════════════════════════════════════════════════════════════════
# ASL Sign Language Model Trainer
# Works with:  dataset/A/img1.jpg  dataset/B/img2.jpg  etc.
# Output:      assets/model/sign_model.tflite
# ═══════════════════════════════════════════════════════════════════════

import os, pathlib, numpy as np, matplotlib.pyplot as plt
os.environ["TF_CPP_MIN_LOG_LEVEL"] = "2"

import tensorflow as tf
from tensorflow.keras import layers, Model
from tensorflow.keras.applications import MobileNetV2
from tensorflow.keras.preprocessing.image import ImageDataGenerator
from tensorflow.keras.callbacks import (
    ModelCheckpoint, EarlyStopping, ReduceLROnPlateau
)

# ── CONFIG ──────────────────────────────────────────────────────────────
DATASET_DIR  = r"C:\Users\hp\sign_app\data_atoz"          # folder containing class subfolders
IMG_SIZE     = (224, 224)
BATCH_SIZE   = 32                 # lower = less RAM usage on CPU
EPOCHS       = 30
FINE_TUNE_EPOCHS = 15
OUTPUT_DIR   = "assets/model"
MODEL_NAME   = "sign_model5.tflite"
# ────────────────────────────────────────────────────────────────────────

def main():
    # ── 1. Check dataset ────────────────────────────────────────────────
    data_path = pathlib.Path(DATASET_DIR)
    classes   = sorted([d.name for d in data_path.iterdir() if d.is_dir()])
    print(f"\n✅ Found {len(classes)} classes: {classes}")
    total_images = sum(len(list(d.glob("*.*")))
                       for d in data_path.iterdir() if d.is_dir())
    print(f"✅ Total images: {total_images}\n")

    # ── 2. Data augmentation (handles varied backgrounds automatically) ──
    # These augmentations teach the model to ignore background color/texture
    train_datagen = ImageDataGenerator(
        rescale            = 1./255,
        validation_split   = 0.2,
        rotation_range     = 15,
        width_shift_range  = 0.1,
        height_shift_range = 0.1,
        zoom_range         = 0.15,
        horizontal_flip    = True,
        brightness_range   = [0.6, 1.4],   # handles different lighting
        fill_mode          = "nearest",
    )

    val_datagen = ImageDataGenerator(
        rescale          = 1./255,
        validation_split = 0.2,
    )

    train_gen = train_datagen.flow_from_directory(
        DATASET_DIR,
        target_size  = IMG_SIZE,
        batch_size   = BATCH_SIZE,
        class_mode   = "categorical",
        subset       = "training",
        shuffle      = True,
    )

    val_gen = val_datagen.flow_from_directory(
        DATASET_DIR,
        target_size  = IMG_SIZE,
        batch_size   = BATCH_SIZE,
        class_mode   = "categorical",
        subset       = "validation",
        shuffle      = False,
    )

    num_classes = len(train_gen.class_indices)
    print(f"\n📊 Classes ({num_classes}): {train_gen.class_indices}\n")

    # Save class order (must match Flutter _labels list)
    os.makedirs(OUTPUT_DIR, exist_ok=True)
    labels_path = os.path.join(OUTPUT_DIR, "labels.txt")
    with open(labels_path, "w") as f:
        for label in sorted(train_gen.class_indices, key=train_gen.class_indices.get):
            f.write(label + "\n")
    print(f"📝 Labels saved to {labels_path}")

    # ── 3. Build model (MobileNetV2 — fast on CPU) ───────────────────────
    base_model = MobileNetV2(
        input_shape = (*IMG_SIZE, 3),
        include_top = False,
        weights     = "imagenet",
    )
    base_model.trainable = False   # freeze base for phase 1

    inputs = tf.keras.Input(shape=(*IMG_SIZE, 3))
    x = base_model(inputs, training=False)
    x = layers.GlobalAveragePooling2D()(x)
    x = layers.Dense(256, activation="relu")(x)
    x = layers.Dropout(0.4)(x)
    x = layers.Dense(128, activation="relu")(x)
    x = layers.Dropout(0.3)(x)
    outputs = layers.Dense(num_classes, activation="softmax")(x)

    model = Model(inputs, outputs)
    model.summary()

    # ── 4. Phase 1 — Train top layers only ──────────────────────────────
    print("\n🚀 Phase 1: Training top layers...\n")
    model.compile(
        optimizer = tf.keras.optimizers.Adam(1e-3),
        loss      = "categorical_crossentropy",
        metrics   = ["accuracy"],
    )

    callbacks_p1 = [
        ModelCheckpoint("best_phase1.keras",
                        save_best_only=True, monitor="val_accuracy",
                        verbose=1),
        EarlyStopping(patience=5, restore_best_weights=True,
                      monitor="val_accuracy", verbose=1),
        ReduceLROnPlateau(factor=0.5, patience=3, verbose=1),
    ]

    history1 = model.fit(
        train_gen,
        validation_data = val_gen,
        epochs          = EPOCHS,
        callbacks       = callbacks_p1,
    )

    # ── 5. Phase 2 — Fine-tune last 30 layers ───────────────────────────
    print("\n🔧 Phase 2: Fine-tuning...\n")
    base_model.trainable = True
    # Freeze all layers except last 30
    for layer in base_model.layers[:-30]:
        layer.trainable = False

    model.compile(
        optimizer = tf.keras.optimizers.Adam(1e-5),  # very low LR
        loss      = "categorical_crossentropy",
        metrics   = ["accuracy"],
    )

    callbacks_p2 = [
        ModelCheckpoint("best_phase2.keras",
                        save_best_only=True, monitor="val_accuracy",
                        verbose=1),
        EarlyStopping(patience=7, restore_best_weights=True,
                      monitor="val_accuracy", verbose=1),
        ReduceLROnPlateau(factor=0.5, patience=3, verbose=1),
    ]

    history2 = model.fit(
        train_gen,
        validation_data = val_gen,
        epochs          = FINE_TUNE_EPOCHS,
        callbacks       = callbacks_p2,
    )

    # ── 6. Evaluate ──────────────────────────────────────────────────────
    print("\n📈 Final evaluation on validation set:")
    loss, acc = model.evaluate(val_gen)
    print(f"   Loss: {loss:.4f}  |  Accuracy: {acc*100:.2f}%\n")

    # ── 7. Plot training curves ──────────────────────────────────────────
    all_acc  = history1.history["accuracy"]  + history2.history["accuracy"]
    all_val  = history1.history["val_accuracy"] + history2.history["val_accuracy"]
    plt.figure(figsize=(10, 4))
    plt.plot(all_acc,  label="Train Accuracy")
    plt.plot(all_val,  label="Val Accuracy")
    plt.axvline(len(history1.history["accuracy"]) - 1,
                color="gray", linestyle="--", label="Fine-tune start")
    plt.legend(); plt.title("Training Accuracy"); plt.grid(True)
    plt.savefig(os.path.join(OUTPUT_DIR, "training_curve.png"), dpi=100)
    print("📊 Training curve saved.")

    # ── 8. Convert to TFLite ─────────────────────────────────────────────
    print("\n⚙️  Converting to TFLite...")
    converter = tf.lite.TFLiteConverter.from_keras_model(model)

    # Quantization — makes model smaller & faster on CPU/mobile
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    # Keep float32 inputs (matches Flutter preprocessing)
    converter.target_spec.supported_types = [tf.float32]

    tflite_model = converter.convert()
    out_path = os.path.join(OUTPUT_DIR, MODEL_NAME)
    with open(out_path, "wb") as f:
        f.write(tflite_model)

    size_mb = os.path.getsize(out_path) / 1024 / 1024
    print(f"\n✅ Model saved: {out_path}  ({size_mb:.2f} MB)")
    print(f"\n🎯 Done! Copy {out_path} to your Flutter assets/model/ folder.")
    print("   Make sure Flutter _labels list matches labels.txt order!\n")


if __name__ == "__main__":
    main()