module github.com/sagernet/sing-openconnect

go 1.24.0

require (
	github.com/anchore/go-lzo v0.1.0
	github.com/google/certificate-transparency-go v1.3.2
	github.com/klauspost/compress v1.18.0
	github.com/pion/dtls/v3 v3.1.5
	github.com/pierrec/lz4/v4 v4.1.21
	github.com/sagernet/sing v0.8.12-0.20260702081104-2ded2af32d3d
	github.com/smallstep/pkcs7 v0.1.1
	github.com/youmark/pkcs8 v0.0.0-20240726163527-a2c0da244d78
	golang.org/x/crypto v0.48.0
	golang.org/x/net v0.49.0
	golang.org/x/sys v0.41.0
)

require (
	github.com/pion/logging v0.2.4 // indirect
	github.com/pion/transport/v4 v4.0.2 // indirect
)

replace (
	github.com/anchore/go-lzo => ../../Vendor/go-modules/github.com/anchore/go-lzo@v0.1.0
	github.com/google/certificate-transparency-go => ../../Vendor/go-modules/github.com/google/certificate-transparency-go@v1.3.2
	github.com/klauspost/compress => ../../Vendor/go-modules/github.com/klauspost/compress@v1.19.1
	github.com/pierrec/lz4/v4 => ../../Vendor/go-modules/github.com/pierrec/lz4/v4@v4.1.26
	github.com/pion/dtls/v3 => ../../Vendor/go-modules/github.com/pion/dtls/v3@v3.1.5
	github.com/pion/logging => ../../Vendor/go-modules/github.com/pion/logging@v0.2.4
	github.com/pion/transport/v4 => ../../Vendor/go-modules/github.com/pion/transport/v4@v4.0.2
	github.com/sagernet/sing => ../sing
	github.com/smallstep/pkcs7 => ../../Vendor/go-modules/github.com/smallstep/pkcs7@v0.1.1
	github.com/youmark/pkcs8 => ../../Vendor/go-modules/github.com/youmark/pkcs8@v0.0.0-20240726163527-a2c0da244d78
	golang.org/x/crypto => ../../Vendor/go-modules/golang.org/x/crypto@v0.54.0
	golang.org/x/net => ../../Vendor/go-modules/golang.org/x/net@v0.57.0
	golang.org/x/sys => ../../Vendor/go-modules/golang.org/x/sys@v0.47.0
	golang.org/x/term => ../../Vendor/go-modules/golang.org/x/term@v0.45.0
	golang.org/x/text => ../../Vendor/go-modules/golang.org/x/text@v0.40.0
)
