import tensorflow as tf

interpreter = tf.lite.Interpreter(model_path=r'c:\Users\Admin\Documents\Uniq_project\trail2\cardamom_measurement_app\assets\models\best_float16.tflite')
interpreter.allocate_tensors()

print("Inputs:")
for i in interpreter.get_input_details():
    print(f"Name: {i['name']}, Shape: {i['shape']}, Type: {i['dtype']}")

print("\nOutputs:")
for o in interpreter.get_output_details():
    print(f"Name: {o['name']}, Shape: {o['shape']}, Type: {o['dtype']}")
