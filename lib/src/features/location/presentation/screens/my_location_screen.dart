import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geocoding/geocoding.dart' as geocoding;
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MyLocationScreen extends StatefulWidget {
  const MyLocationScreen({super.key});

  @override
  State<MyLocationScreen> createState() => _MyLocationScreenState();
}

class _MyLocationScreenState extends State<MyLocationScreen> {
  static const LatLng _defaultCityCenter = LatLng(20.96737, -89.592586);
  static const double _defaultZoom = 15;
  static const String _savedAddressesKey = 'sittara_saved_addresses';
  static const String _lastConfirmedKey = 'sittara_last_confirmed_address';

  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _referenceController = TextEditingController();

  final List<AddressSuggestion> _searchSuggestions = [];

  List<SavedAddress> _savedAddresses = const [];
  SavedAddress? _lastConfirmedAddress;

  LatLng _cameraCenter = _defaultCityCenter;
  double _currentZoom = _defaultZoom;
  LatLng? _pendingCenter;
  double? _pendingZoom;

  bool _isMapReady = false;
  bool _locationPermissionGranted = false;
  bool _isRequestInProgress = false;
  bool _isLoadingLocation = false;
  bool _hasInternetConnection = true;
  bool _mapLoadFailed = false;
  bool _isReverseGeocoding = false;

  double _searchRadiusKm = 3;
  String _selectedAddress =
      'Mueve el mapa o busca una dirección para seleccionar tu ubicación.';

  Timer? _searchDebounce;
  Timer? _reverseGeocodeDebounce;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchQueryChanged);
    _initializeSavedAddresses();
    _initializeLocation();
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchQueryChanged);
    _searchController.dispose();
    _referenceController.dispose();
    _searchDebounce?.cancel();
    _reverseGeocodeDebounce?.cancel();
    super.dispose();
  }

  Future<void> _initializeSavedAddresses() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_savedAddressesKey) ?? [];

    List<SavedAddress> addresses;
    if (stored.isEmpty) {
      addresses = _sampleAddresses;
      await prefs.setStringList(
        _savedAddressesKey,
        addresses.map((address) => address.toJson()).toList(),
      );
    } else {
      addresses = stored
          .map((item) => SavedAddress.fromJson(item))
          .whereType<SavedAddress>()
          .toList();
    }

    final lastJson = prefs.getString(_lastConfirmedKey);
    final last =
        lastJson != null ? SavedAddress.fromJson(lastJson) : null;

    if (!mounted) return;

    setState(() {
      _savedAddresses = addresses;
      _lastConfirmedAddress = last;
      if (last != null) {
        _cameraCenter = last.latLng;
        _selectedAddress = last.description;
        _referenceController.text = last.reference ?? '';
      }
    });

    if (last != null) {
      unawaited(_moveCamera(last.latLng));
    }
  }

  Future<void> _initializeLocation() async {
    setState(() {
      _isLoadingLocation = true;
    });

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() {
          _locationPermissionGranted = false;
        });
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        setState(() {
          _locationPermissionGranted = false;
        });
        return;
      }

      setState(() {
        _locationPermissionGranted = true;
      });

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      final center = LatLng(position.latitude, position.longitude);
      await _moveCamera(center);
      await _updateAddressFromCoordinates(center);
    } on TimeoutException catch (_) {
      if (!mounted) return;
      setState(() {
        _hasInternetConnection = false;
      });
    } catch (_) {
      // Ignore errors but keep UI responsive.
    } finally {
      if (!mounted) return;
      setState(() {
        _isLoadingLocation = false;
      });
    }
  }

  Future<void> _moveCamera(
    LatLng target, {
    double? zoom,
    bool withAnimation = false,
  }) async {
    if (!mounted) return;

    setState(() {
      _cameraCenter = target;
      if (zoom != null) {
        _currentZoom = zoom;
      }
    });

    if (!_isMapReady) {
      _pendingCenter = target;
      _pendingZoom = zoom ?? _currentZoom;
      return;
    }

    if (withAnimation) {
      _mapController.rotate(0);
    }
    _mapController.move(target, zoom ?? _currentZoom);
  }

  Future<void> _updateAddressFromCoordinates(LatLng coords) async {
    setState(() {
      _isReverseGeocoding = true;
    });

    try {
      final placemarks = await geocoding.placemarkFromCoordinates(
        coords.latitude,
        coords.longitude,
      );

      if (!mounted) return;

      final placemark = placemarks.isNotEmpty ? placemarks.first : null;
      final formatted = _formatPlacemark(placemark, coords);

      setState(() {
        _selectedAddress = formatted;
        _hasInternetConnection = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasInternetConnection = false;
        _selectedAddress =
            'No pudimos obtener la dirección de esta ubicación. Intenta de nuevo.';
      });
    } finally {
      if (!mounted) return;
      setState(() {
        _isReverseGeocoding = false;
      });
    }
  }

  void _onSearchQueryChanged() {
    _searchDebounce?.cancel();
    final query = _searchController.text.trim();

    if (query.isEmpty) {
      setState(() {
        _searchSuggestions.clear();
      });
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_fetchSearchSuggestions(query));
    });
  }

  Future<void> _fetchSearchSuggestions(String query) async {
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/search'
        '?format=json&addressdetails=1&limit=5&q=${Uri.encodeQueryComponent(query)}',
      );
      final response = await http.get(
        uri,
        headers: const {
          'User-Agent': 'SittaraApp/1.0 (sittara@example.com)',
        },
      );

      if (response.statusCode != 200) {
        throw Exception('Nominatim status: ${response.statusCode}');
      }

      final results = (jsonDecode(response.body) as List<dynamic>)
          .map((item) => AddressSuggestion.fromJson(item))
          .whereType<AddressSuggestion>()
          .toList();

      if (!mounted) return;
      setState(() {
        _hasInternetConnection = true;
        _searchSuggestions
          ..clear()
          ..addAll(results);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasInternetConnection = false;
        _searchSuggestions.clear();
      });
    }
  }

  Future<void> _requestPermissionOrOpenSettings() async {
    setState(() {
      _isRequestInProgress = true;
    });

    try {
      final permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
        return;
      }

      if (permission == LocationPermission.denied) {
        setState(() {
          _locationPermissionGranted = false;
        });
        return;
      }

      setState(() {
        _locationPermissionGranted = true;
      });
      await _initializeLocation();
    } finally {
      if (!mounted) return;
      setState(() {
        _isRequestInProgress = false;
      });
    }
  }

  Future<void> _openLocationSettings() async {
    try {
      final opened = await Geolocator.openLocationSettings();
      if (!mounted) return;
      if (!opened) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudieron abrir los ajustes de ubicación.'),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Esta plataforma no admite abrir ajustes de ubicación.'),
        ),
      );
    }
  }

  void _scheduleReverseGeocode(LatLng center) {
    _reverseGeocodeDebounce?.cancel();
    _reverseGeocodeDebounce = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(_updateAddressFromCoordinates(center)),
    );
  }

  Future<void> _confirmCurrentLocation() async {
    final reference = _referenceController.text.trim();
    final address = SavedAddress(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      label: 'Dirección ${_savedAddresses.length + 1}',
      description: _selectedAddress,
      latitude: _cameraCenter.latitude,
      longitude: _cameraCenter.longitude,
      type: SavedAddressType.other,
      reference: reference.isEmpty ? null : reference,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastConfirmedKey, address.toJson());

    final alreadySaved = _savedAddresses.any(
      (item) => item.isSameLocation(address),
    );

    List<SavedAddress> updated = _savedAddresses;
    if (!alreadySaved) {
      updated = [..._savedAddresses, address];
      await _persistSavedAddresses(updated);
    }

    if (!mounted) return;
    setState(() {
      _lastConfirmedAddress = address;
      _savedAddresses = updated;
    });

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Ubicación confirmada. Mostraremos restaurantes cercanos.',
        ),
      ),
    );
  }

  Future<void> _saveCurrentLocationAsFavorite() async {
    final reference = _referenceController.text.trim();
    final address = SavedAddress(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      label: 'Dirección guardada ${_savedAddresses.length + 1}',
      description: _selectedAddress,
      latitude: _cameraCenter.latitude,
      longitude: _cameraCenter.longitude,
      type: SavedAddressType.other,
      reference: reference.isEmpty ? null : reference,
    );

    final updated = [..._savedAddresses, address];
    await _persistSavedAddresses(updated);

    if (!mounted) return;
    setState(() {
      _savedAddresses = updated;
    });
  }

  Future<void> _persistSavedAddresses(List<SavedAddress> addresses) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _savedAddressesKey,
      addresses.map((address) => address.toJson()).toList(),
    );
  }

  Future<void> _handleSavedAddressAction(
    String action,
    SavedAddress address,
  ) async {
    switch (action) {
      case 'edit':
        await _renameSavedAddress(address);
        break;
      case 'delete':
        await _deleteSavedAddress(address);
        break;
    }
  }

  Future<void> _renameSavedAddress(SavedAddress address) async {
    final controller = TextEditingController(text: address.label);
    final newLabel = await showDialog<String?>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Renombrar dirección'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'Nombre',
              hintText: 'Ej. Casa, Trabajo…',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    );

    if (newLabel == null || newLabel.isEmpty) {
      return;
    }

    final updated = _savedAddresses.map((item) {
      if (item.id == address.id) {
        return item.copyWith(label: newLabel);
      }
      return item;
    }).toList();

    await _persistSavedAddresses(updated);

    if (!mounted) return;
    setState(() {
      _savedAddresses = updated;
    });
  }

  Future<void> _deleteSavedAddress(SavedAddress address) async {
    final updated = _savedAddresses.where((item) => item.id != address.id).toList();
    await _persistSavedAddresses(updated);

    if (!mounted) return;
    setState(() {
      _savedAddresses = updated;
    });
  }

  Future<void> _selectSavedAddress(SavedAddress address) async {
    await _moveCamera(address.latLng);
    await _updateAddressFromCoordinates(address.latLng);

    if (!mounted) return;
    setState(() {
      _referenceController.text = address.reference ?? '';
    });
  }

  void _onSuggestionSelected(AddressSuggestion suggestion) {
    FocusScope.of(context).unfocus();
    _searchController.text = suggestion.displayName;
    setState(() {
      _searchSuggestions.clear();
      _selectedAddress = suggestion.displayName;
    });

    _referenceController.clear();
    unawaited(_moveCamera(suggestion.latLng, zoom: 16));
    unawaited(_updateAddressFromCoordinates(suggestion.latLng));
  }

  void _onUsePreviousLocation() {
    final last = _lastConfirmedAddress;
    if (last == null) return;
    unawaited(_selectSavedAddress(last));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            } else {
              Navigator.of(context).pushReplacementNamed('/home');
            }
          },
        ),
        centerTitle: true,
        title: const Text('Mi ubicación'),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('¿Por qué necesitamos tu ubicación?'),
                  content: const Text(
                    'Usamos tu ubicación para mostrarte los restaurantes más cercanos '
                    'y ayudarte a reservar más rápido.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Entendido'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: _buildBottomActionBar(context),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 140),
          children: [
            _buildLocationStatusCard(context),
            if (!_hasInternetConnection && !_locationPermissionGranted)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: _buildAlertCard(
                  context,
                  title: 'No pudimos obtener tu ubicación ni cargar el mapa.',
                  message:
                      'Revisa tu conexión a internet o escribe tu dirección manualmente.',
                  icon: Icons.error_outline_rounded,
                ),
              ),
            const SizedBox(height: 20),
            _buildSearchFieldSection(context),
            const SizedBox(height: 20),
            _buildMapSection(context),
            const SizedBox(height: 20),
            _buildSelectedAddressCard(context),
            const SizedBox(height: 24),
            _buildSavedAddressesSection(context),
            const SizedBox(height: 24),
            _buildSearchRadiusSection(context),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationStatusCard(BuildContext context) {
    final theme = Theme.of(context);

    final icon = _locationPermissionGranted
        ? Icons.check_circle_rounded
        : Icons.warning_amber_rounded;
    final iconColor = _locationPermissionGranted
        ? theme.colorScheme.primary
        : theme.colorScheme.error;
    final title = _locationPermissionGranted
        ? 'Ubicación activada'
        : 'No pudimos acceder a tu ubicación';
    final message = _locationPermissionGranted
        ? 'Usaremos tu ubicación actual para mostrarte restaurantes cercanos.'
        : 'Activa los permisos de ubicación o selecciona una dirección manualmente.';

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: iconColor, size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        message,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        _isRequestInProgress ? null : _requestPermissionOrOpenSettings,
                    icon: const Icon(Icons.my_location_rounded),
                    label: _isRequestInProgress
                        ? const Text('Solicitando...')
                        : const Text('Activar ubicación'),
                  ),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: _openLocationSettings,
                  child: const Text('Abrir ajustes'),
                ),
              ],
            ),
            if (_isLoadingLocation)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchFieldSection(BuildContext context) {
    final theme = Theme.of(context);
    final showSuggestions = _searchController.text.trim().isNotEmpty &&
        _searchSuggestions.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _searchController,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Buscar dirección (calle, colonia, ciudad)',
            prefixIcon: const Icon(Icons.search_rounded),
            filled: true,
            fillColor: theme.colorScheme.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onSubmitted: _fetchSearchSuggestions,
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: showSuggestions
              ? Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                    child: ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemBuilder: (context, index) {
                        final suggestion = _searchSuggestions[index];
                        return ListTile(
                          leading: Icon(
                            Icons.place_outlined,
                            color: theme.colorScheme.primary,
                          ),
                          title: Text(suggestion.primaryText),
                          subtitle: Text(suggestion.secondaryText ?? ''),
                          onTap: () => _onSuggestionSelected(suggestion),
                        );
                      },
                      separatorBuilder: (_, __) => const Divider(height: 0),
                      itemCount: _searchSuggestions.length,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildMapSection(BuildContext context) {
    final theme = Theme.of(context);

    if (_mapLoadFailed) {
      return _buildMapPlaceholder(
        context,
        icon: Icons.error_outline_rounded,
        message: 'Error al cargar el mapa. Intenta de nuevo más tarde.',
      );
    }

    return Stack(
      children: [
        Container(
          height: 320,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.4),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _cameraCenter,
                initialZoom: _currentZoom,
                onMapReady: () {
                  if (!mounted) return;
                  setState(() {
                    _isMapReady = true;
                  });
                  if (_pendingCenter != null) {
                    _mapController.move(
                      _pendingCenter!,
                      _pendingZoom ?? _currentZoom,
                    );
                    _pendingCenter = null;
                    _pendingZoom = null;
                  }
                },
                onMapEvent: (event) {
                  if (event is MapEventMove) {
                    setState(() {
                      _cameraCenter = event.camera.center;
                    });
                  }
                  if (event is MapEventMoveEnd) {
                    setState(() {
                      _cameraCenter = event.camera.center;
                      _currentZoom = event.camera.zoom;
                    });
                    _scheduleReverseGeocode(event.camera.center);
                  }
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.sittara.app',
                  maxZoom: 19,
                  tileProvider: NetworkTileProvider(),
                  errorTileCallback: (tile, error, stackTrace) {
                    if (mounted && !_mapLoadFailed) {
                      setState(() {
                        _mapLoadFailed = true;
                      });
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: true,
            child: Center(
              child: Icon(
                Icons.place_rounded,
                size: 40,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 16,
          right: 16,
          child: Column(
            children: [
              _MapControlButton(
                icon: Icons.my_location_rounded,
                tooltip: 'Centrar en mi ubicación',
                onPressed: _locationPermissionGranted
                    ? () => _initializeLocation()
                    : null,
              ),
              const SizedBox(height: 12),
              _MapControlButton(
                icon: Icons.add_rounded,
                tooltip: 'Acercar',
                onPressed: () {
                  final newZoom = (_currentZoom + 1).clamp(1.0, 18.0);
                  unawaited(_moveCamera(_cameraCenter, zoom: newZoom));
                },
              ),
              const SizedBox(height: 12),
              _MapControlButton(
                icon: Icons.remove_rounded,
                tooltip: 'Alejar',
                onPressed: () {
                  final newZoom = (_currentZoom - 1).clamp(1.0, 18.0);
                  unawaited(_moveCamera(_cameraCenter, zoom: newZoom));
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSelectedAddressCard(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Dirección seleccionada',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_isReverseGeocoding)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _selectedAddress,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _referenceController,
              decoration: const InputDecoration(
                labelText: 'Referencias (opcional)',
                hintText: 'Frente a la tienda azul, cerca del parque…',
              ),
              maxLines: 2,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Próximamente podrás editar manualmente esta dirección.',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.edit_location_alt_outlined),
                label: const Text('Editar dirección manualmente'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedAddressesSection(BuildContext context) {
    final theme = Theme.of(context);
    final hasSavedAddresses = _savedAddresses.isNotEmpty;

    if (!hasSavedAddresses) {
      return Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.add_location_alt_outlined,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Mis direcciones guardadas',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Aún no tienes direcciones guardadas.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Guarda tu casa o trabajo para reservar más rápido en Sittara.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _saveCurrentLocationAsFavorite,
                child: const Text('Guardar dirección actual'),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Mis direcciones guardadas',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemBuilder: (context, index) {
            final savedAddress = _savedAddresses[index];
            return Card(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 0,
              child: ListTile(
                leading: Icon(
                  savedAddress.icon,
                  color: theme.colorScheme.primary,
                ),
                title: Text(savedAddress.label),
                subtitle: Text(savedAddress.description),
                onTap: () => _selectSavedAddress(savedAddress),
                trailing: PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (value) =>
                      _handleSavedAddressAction(value, savedAddress),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'edit',
                      child: Text('Editar'),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('Eliminar'),
                    ),
                  ],
                ),
              ),
            );
          },
          separatorBuilder: (_, __) => const SizedBox(height: 12),
          itemCount: _savedAddresses.length,
        ),
      ],
    );
  }

  Widget _buildSearchRadiusSection(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Radio de búsqueda',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            Slider(
              value: _searchRadiusKm,
              min: 1,
              max: 10,
              divisions: 9,
              label: '${_searchRadiusKm.toStringAsFixed(0)} km',
              onChanged: (value) {
                setState(() {
                  _searchRadiusKm = value;
                });
              },
            ),
            Text(
              'Mostrar restaurantes en un radio de: '
              '${_searchRadiusKm.toStringAsFixed(0)} km',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMapPlaceholder(
    BuildContext context, {
    required IconData icon,
    required String message,
  }) {
    final theme = Theme.of(context);

    return Container(
      height: 260,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: theme.colorScheme.surface,
        border: Border.all(
          color: theme.colorScheme.outlineVariant,
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 36, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlertCard(
    BuildContext context, {
    required String title,
    required String message,
    required IconData icon,
  }) {
    final theme = Theme.of(context);

    return Card(
      color: theme.colorScheme.errorContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: theme.colorScheme.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActionBar(BuildContext context) {
    final hasPreviousLocation = _lastConfirmedAddress != null;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasPreviousLocation)
              TextButton(
                onPressed: _onUsePreviousLocation,
                child: const Text('Usar ubicación anterior'),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _confirmCurrentLocation,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Text('Confirmar ubicación'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatPlacemark(
    geocoding.Placemark? placemark,
    LatLng coords,
  ) {
    if (placemark == null) {
      return 'Lat: ${coords.latitude.toStringAsFixed(5)}, '
          'Lng: ${coords.longitude.toStringAsFixed(5)}';
    }

    final parts = [
      placemark.street,
      placemark.subLocality,
      placemark.locality,
      placemark.administrativeArea,
      placemark.country,
    ].where((element) => element != null && element.trim().isNotEmpty);

    return parts.map((e) => e!.trim()).join(', ');
  }

  List<SavedAddress> get _sampleAddresses => const [
        SavedAddress(
          id: 'sample-home',
          label: 'Casa',
          description: 'Calle 20 #123, Col. Centro, Mérida, Yucatán',
          latitude: 20.9707,
          longitude: -89.6225,
          type: SavedAddressType.home,
        ),
        SavedAddress(
          id: 'sample-work',
          label: 'Trabajo',
          description: 'Av. Tecnológico 456, Mérida, Yucatán',
          latitude: 20.9843,
          longitude: -89.6151,
          type: SavedAddressType.work,
        ),
        SavedAddress(
          id: 'sample-other',
          label: 'Depto de Ana',
          description: 'Calle 10 #321, Col. México, Mérida, Yucatán',
          latitude: 20.9987,
          longitude: -89.6334,
          type: SavedAddressType.other,
        ),
      ];
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.icon,
    required this.tooltip,
    this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(28),
        elevation: 2,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            height: 48,
            width: 48,
            child: Icon(
              icon,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

enum SavedAddressType { home, work, other }

class SavedAddress {
  const SavedAddress({
    required this.id,
    required this.label,
    required this.description,
    required this.latitude,
    required this.longitude,
    required this.type,
    this.reference,
  });

  final String id;
  final String label;
  final String description;
  final double latitude;
  final double longitude;
  final SavedAddressType type;
  final String? reference;

  LatLng get latLng => LatLng(latitude, longitude);

  IconData get icon {
    switch (type) {
      case SavedAddressType.home:
        return Icons.home_rounded;
      case SavedAddressType.work:
        return Icons.work_outline_rounded;
      case SavedAddressType.other:
        return Icons.place_outlined;
    }
  }

  SavedAddress copyWith({
    String? label,
    String? description,
    double? latitude,
    double? longitude,
    SavedAddressType? type,
    String? reference,
  }) {
    return SavedAddress(
      id: id,
      label: label ?? this.label,
      description: description ?? this.description,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      type: type ?? this.type,
      reference: reference ?? this.reference,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'label': label,
      'description': description,
      'latitude': latitude,
      'longitude': longitude,
      'type': type.name,
      'reference': reference,
    };
  }

  String toJson() => jsonEncode(toMap());

  static SavedAddress? fromJson(String source) {
    try {
      final map = jsonDecode(source) as Map<String, dynamic>;
      return SavedAddress(
        id: map['id'] as String,
        label: map['label'] as String,
        description: map['description'] as String,
        latitude: (map['latitude'] as num).toDouble(),
        longitude: (map['longitude'] as num).toDouble(),
        type: SavedAddressType.values.firstWhere(
          (value) => value.name == map['type'],
          orElse: () => SavedAddressType.other,
        ),
        reference: map['reference'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  bool isSameLocation(SavedAddress other) {
    const tolerance = 0.0001;
    return (latitude - other.latitude).abs() < tolerance &&
        (longitude - other.longitude).abs() < tolerance;
  }
}

class AddressSuggestion {
  const AddressSuggestion({
    required this.displayName,
    required this.latitude,
    required this.longitude,
    this.secondaryText,
  });

  final String displayName;
  final double latitude;
  final double longitude;
  final String? secondaryText;

  String get primaryText => displayName.split(',').first.trim();

  LatLng get latLng => LatLng(latitude, longitude);

  static AddressSuggestion? fromJson(dynamic data) {
    if (data is! Map<String, dynamic>) return null;
    final lat = double.tryParse(data['lat'] as String? ?? '');
    final lon = double.tryParse(data['lon'] as String? ?? '');
    if (lat == null || lon == null) return null;

    final displayName = data['display_name'] as String? ?? '';
    if (displayName.isEmpty) return null;

    final address = data['address'] as Map<String, dynamic>?;
    final secondary = [
      address?['road'],
      address?['city'],
      address?['state'],
    ].whereType<String>().map((part) => part.trim()).join(', ');

    return AddressSuggestion(
      displayName: displayName,
      latitude: lat,
      longitude: lon,
      secondaryText: secondary.isEmpty ? null : secondary,
    );
  }
}

