func.func @main(%arg0: tensor<6x4xf64>, %arg1: tensor<3x4xf64>, %arg2: tensor<3x4xf64>, %arg3: tensor<f64>, %arg4: tensor<4x4xf64>, %arg5: tensor<4x5xf64>, %arg6: tensor<5x4xf64>, %arg7: tensor<5xf64>, %arg8: tensor<f64>, %arg9: tensor<4xf64>) -> tensor<6x4xf64> {
    %0 = stablehlo.dot_general %arg1, %arg0, contracting_dims = [1] x [1] : (tensor<3x4xf64>, tensor<6x4xf64>) -> tensor<3x6xf64>
    %1 = stablehlo.transpose %0, dims = [1, 0] : (tensor<3x6xf64>) -> tensor<6x3xf64>
    %2 = stablehlo.dot_general %arg2, %arg0, contracting_dims = [1] x [1] : (tensor<3x4xf64>, tensor<6x4xf64>) -> tensor<3x6xf64>
    %3 = stablehlo.transpose %2, dims = [1, 0] : (tensor<3x6xf64>) -> tensor<6x3xf64>
    %4 = stablehlo.dot_general %1, %3, contracting_dims = [1] x [1] : (tensor<6x3xf64>, tensor<6x3xf64>) -> tensor<6x6xf64>
    %5 = stablehlo.broadcast_in_dim %arg3, dims = [] : (tensor<f64>) -> tensor<6x6xf64>
    %6 = stablehlo.divide %4, %5 : tensor<6x6xf64>
    %7 = stablehlo.exponential %6 : tensor<6x6xf64>
    %8 = stablehlo.constant dense<0x0000000000000000> : tensor<f64>
    %9 = stablehlo.reduce(%7 init: %8) applies stablehlo.add across dimensions = [1] : (tensor<6x6xf64>, tensor<f64>) -> tensor<6xf64>
    %10 = stablehlo.broadcast_in_dim %9, dims = [0] : (tensor<6xf64>) -> tensor<6x6xf64>
    %11 = stablehlo.divide %7, %10 : tensor<6x6xf64>
    %12 = stablehlo.dot_general %arg4, %arg0, contracting_dims = [1] x [1] : (tensor<4x4xf64>, tensor<6x4xf64>) -> tensor<4x6xf64>
    %13 = stablehlo.transpose %12, dims = [1, 0] : (tensor<4x6xf64>) -> tensor<6x4xf64>
    %14 = stablehlo.dot_general %11, %13, contracting_dims = [1] x [0] : (tensor<6x6xf64>, tensor<6x4xf64>) -> tensor<6x4xf64>
    %15 = stablehlo.add %arg0, %14 : tensor<6x4xf64>
    %16 = stablehlo.dot_general %arg6, %15, contracting_dims = [1] x [1] : (tensor<5x4xf64>, tensor<6x4xf64>) -> tensor<5x6xf64>
    %17 = stablehlo.transpose %16, dims = [1, 0] : (tensor<5x6xf64>) -> tensor<6x5xf64>
    %18 = stablehlo.broadcast_in_dim %arg7, dims = [1] : (tensor<5xf64>) -> tensor<6x5xf64>
    %19 = stablehlo.add %17, %18 : tensor<6x5xf64>
    %20 = stablehlo.broadcast_in_dim %arg8, dims = [] : (tensor<f64>) -> tensor<6x5xf64>
    %21 = stablehlo.maximum %19, %20 : tensor<6x5xf64>
    %22 = stablehlo.dot_general %arg5, %21, contracting_dims = [1] x [1] : (tensor<4x5xf64>, tensor<6x5xf64>) -> tensor<4x6xf64>
    %23 = stablehlo.transpose %22, dims = [1, 0] : (tensor<4x6xf64>) -> tensor<6x4xf64>
    %24 = stablehlo.broadcast_in_dim %arg9, dims = [1] : (tensor<4xf64>) -> tensor<6x4xf64>
    %25 = stablehlo.add %23, %24 : tensor<6x4xf64>
    %26 = stablehlo.add %15, %25 : tensor<6x4xf64>
    return %26 : tensor<6x4xf64>
}
